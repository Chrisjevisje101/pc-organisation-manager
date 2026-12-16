#requires -Version 5.1
param([ValidateRange(0,600)][int]$TestSeconden=0)
. (Join-Path $PSScriptRoot 'Modules\Beleid.ps1')
Assert-ManagerPolicy
$ErrorActionPreference='Stop'
$root=$PSScriptRoot; $data=Join-Path $root 'Gegevens'
foreach ($name in 'VeiligeActies','Scannen','Automatisering','Centrum','Regels') { . (Join-Path $root ('Modules\'+$name+'.ps1')) }
try { $lock=Open-CentreLock (Join-Path $data 'watcher.lock') }
catch {
  if ($_.Exception.GetBaseException() -is [IO.IOException] -and ($_.Exception.GetBaseException().HResult -band 0xffff) -in @(32,33)) { return }
  throw
}
$watchers=@{}
try {
  if (!('PcomDirectorySignal' -as [type])) {
    Add-Type -TypeDefinition @"
using System;
using System.IO;
using System.Threading;
public sealed class PcomDirectorySignal : IDisposable {
    private readonly FileSystemWatcher watcher;
    private int dirty;
    public PcomDirectorySignal(string path) {
        watcher = new FileSystemWatcher(path);
        watcher.NotifyFilter = NotifyFilters.FileName | NotifyFilters.Size | NotifyFilters.LastWrite;
        watcher.Created += (_, e) => Mark();
        watcher.Changed += (_, e) => Mark();
        watcher.Renamed += (_, e) => Mark();
        watcher.Error += (_, e) => Mark();
        watcher.EnableRaisingEvents = true;
    }
    private void Mark() { Interlocked.Exchange(ref dirty, 1); }
    public bool Take() { return Interlocked.Exchange(ref dirty, 0) != 0; }
    public void Dispose() { watcher.Dispose(); }
}
"@
  }
  $started=[datetime]::UtcNow
  $next=[datetime]::MinValue
  $settingsDue=[datetime]::MinValue
  $debounce=[datetime]::MaxValue
  while (!$TestSeconden -or ([datetime]::UtcNow-$started).TotalSeconds -lt $TestSeconden) {
    $now=[datetime]::UtcNow
    if ($now -ge $settingsDue) {
      $legacy=Read-MaintenanceConfig (Join-Path $data 'instellingen.json')
      $settings=Get-CentreSettings $data
      $scope=Get-CentreRuleScope
      $sources=@()
      if ($settings.Watcher -and !$legacy.Gepauzeerd) {
        $sources=@(Get-CentreRules $data | Where-Object { $_.Aan -and $_.Goedgekeurd -and $_.Bron -in $scope.Sources } |
          Select-Object -ExpandProperty Bron -Unique | Where-Object { !(Test-ManagerExtraExclusion $_ @($legacy.ExtraUitsluitingen)) })
      }
      foreach ($p in @($watchers.Keys)) { if ($p -notin $sources) { $watchers[$p].Dispose(); $watchers.Remove($p) } }
      foreach ($source in $sources) {
        try {
          $path=Assert-PlainPath $source
          if (!$watchers.ContainsKey($path) -and [IO.Directory]::Exists($path)) { $watchers[$path]=[PcomDirectorySignal]::new($path) }
        } catch { Write-Verbose 'Watcher kon een bron niet bewaken. De vangnetcontrole blijft actief.' }
      }
      Write-CentreJson (Join-Path $data 'watcher-status.json') @{Tijd=(Get-Date).ToString('o');Pid=$PID;Bronnen=$watchers.Count}
      $settingsDue=$now.AddSeconds(60)
    }
    foreach ($watcher in $watchers.Values) {
      if ($watcher.Take() -and $debounce -eq [datetime]::MaxValue) { $debounce=$now.AddSeconds(5) }
    }
    if ($now -ge $next -or $now -ge $debounce) {
      $arguments=@('-NoProfile','-ExecutionPolicy','RemoteSigned','-File',(Join-Path $root 'Onderhoud.ps1'))
      if ($now -ge $debounce) { $arguments+='-Gebeurtenis'; $debounce=[datetime]::MaxValue }
      & powershell.exe @arguments
      $next=[datetime]::UtcNow.AddSeconds(60)
    }
    Start-Sleep -Seconds 5
  }
} finally {
  foreach ($watcher in $watchers.Values) { $watcher.Dispose() }
  $lock.Dispose()
}

