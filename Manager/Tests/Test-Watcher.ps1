#requires -Version 5.1
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot -Parent
$fixture=Join-Path $PSScriptRoot ('watcher-test-'+[guid]::NewGuid().ToString('N'))
$modules=Join-Path $fixture 'Modules'; $data=Join-Path $fixture 'Gegevens'; $source=Join-Path $fixture 'bron'
$process=$null
$oldTestRoot=$env:PCOM_TEST_WATCH_ROOT
foreach ($p in $modules,$data,$source) { [void][IO.Directory]::CreateDirectory($p) }
try {
  Copy-Item -LiteralPath (Join-Path $root 'AutomationWatcher.ps1') -Destination $fixture
  foreach ($name in 'Beleid','VeiligeActies','Automatisering','Centrum','Regels','Scannen') {
    Copy-Item -LiteralPath (Join-Path $root "Modules\$name.ps1") -Destination $modules
  }
  $env:PCOM_TEST_WATCH_ROOT=$source
  'function Get-CentreRuleScope { [pscustomobject]@{Sources=@($env:PCOM_TEST_WATCH_ROOT)} }' | Add-Content -Encoding UTF8 (Join-Path $modules 'Regels.ps1')
  'param([switch]$Gebeurtenis); [IO.File]::AppendAllText((Join-Path $PSScriptRoot "gebeurtenissen.txt"), ([string]$Gebeurtenis + [Environment]::NewLine))' | Set-Content -Encoding UTF8 (Join-Path $fixture 'Onderhoud.ps1')
  @{Gepauzeerd=$false;RapportIntervalDagen=30;DuplicaatIntervalDagen=30;OrganiseerIntervalDagen=1;ExtraUitsluitingen=@()} |
    ConvertTo-Json | Set-Content -Encoding UTF8 (Join-Path $data 'instellingen.json')
  @{Regels=@(@{Aan=$true;Goedgekeurd=$true;Bron=$source})} |
    ConvertTo-Json -Depth 4 | Set-Content -Encoding UTF8 (Join-Path $data 'regels.json')
  $command='-NoProfile -ExecutionPolicy RemoteSigned -File "'+(Join-Path $fixture 'AutomationWatcher.ps1')+'" -TestSeconden 40'
  $log=Join-Path $fixture 'gebeurtenissen.txt'
  $stderr=Join-Path $fixture 'procesfouten.txt'
  $process=Start-Process powershell.exe -ArgumentList $command -WindowStyle Hidden -PassThru -RedirectStandardError $stderr
  $limit=[datetime]::UtcNow.AddSeconds(35)
  function Wait-EventCount([string]$Event,[int]$Count) {
    while ([datetime]::UtcNow -lt $limit -and !$process.HasExited) {
      if ([IO.File]::Exists($log) -and @([IO.File]::ReadAllLines($log) | Where-Object {$_ -eq $Event}).Count -ge $Count) { return }
      Start-Sleep -Milliseconds 250
    }
    if (!$process.HasExited) { $process.Kill(); $null=$process.WaitForExit(5000) }
    $details=if ([IO.File]::Exists($log)) { [IO.File]::ReadAllText($log) } else {'Geen onderhoudsoproepen.'}
    throw "Watcherevent $Event/$Count ontbreekt. $details $([IO.File]::ReadAllText($stderr))"
  }
  Wait-EventCount 'False' 1
  $file=Join-Path $source 'synthetisch.txt'
  [IO.File]::WriteAllText($file,'nieuw')
  Wait-EventCount 'True' 1
  [IO.File]::AppendAllText($file,' en gewijzigd')
  Wait-EventCount 'True' 2
  'Zelfstandige watcher detecteert aanmaken en wijzigen en voert het vangnet bij start uit.'
} finally {
  $env:PCOM_TEST_WATCH_ROOT=$oldTestRoot
  if ($process) {
    if (!$process.HasExited) { $process.Kill(); $null=$process.WaitForExit(5000) }
    $process.Dispose()
  }
  $resolved=(Resolve-Path -LiteralPath $fixture).Path
  if ([IO.Path]::GetDirectoryName($resolved) -eq $PSScriptRoot -and [IO.Path]::GetFileName($resolved) -match '^watcher-test-[a-f0-9]{32}$') {
    Remove-Item -LiteralPath $resolved -Recurse -Force
  }
}

