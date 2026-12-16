function Initialize-CloudStatus {
 if ('ManagerCloudStatus' -as [type]) { return }
 Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class ManagerCloudStatus {
 [StructLayout(LayoutKind.Sequential)] struct FileTime { public uint low; public uint high; }
 [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)] struct FindData { public uint attributes; public FileTime creation; public FileTime access; public FileTime write; public uint sizeHigh; public uint sizeLow; public uint tag; public uint reserved; [MarshalAs(UnmanagedType.ByValTStr,SizeConst=260)] public string name; [MarshalAs(UnmanagedType.ByValTStr,SizeConst=14)] public string shortName; }
 [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)] static extern IntPtr FindFirstFile(string path,out FindData data);
 [DllImport("kernel32.dll")] static extern bool FindClose(IntPtr h);
 [DllImport("CldApi.dll")] static extern uint CfGetPlaceholderStateFromFindData(ref FindData data);
 public static uint State(string path) { FindData d; IntPtr h=FindFirstFile(path,out d); if (h==new IntPtr(-1)) throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error()); try { return CfGetPlaceholderStateFromFindData(ref d); } finally { FindClose(h); } }
}
'@
}
function Get-CloudSyncSummary([string]$BackupRoot,[string]$JournalPath='') {
 Initialize-CloudStatus
 $null=Assert-PlainPath $BackupRoot
 $total=0; $inSync=0; $other=0; $errors=0
 foreach($name in 'Versies','Verwijzingen') {
  $dir=Join-Path $BackupRoot $name; $null=Assert-PlainPath $dir
  if (!(Test-Path -LiteralPath $dir -PathType Container)) { continue }
  foreach($f in @(Get-ChildItem -LiteralPath $dir -File -Force -ErrorAction Stop)) {
   $total++
   try {
    if (($name -eq 'Versies' -and $f.Name -notmatch '^[a-f0-9]{64}\.version$') -or ($name -eq 'Verwijzingen' -and $f.Name -notmatch '^[a-f0-9]{64}-[a-f0-9]{64}\.json$')) { $other++; continue }
    if (($f.Attributes -band [IO.FileAttributes]::ReparsePoint) -and !(Test-AllowedCloudReparse $f.FullName)) { $errors++; continue }
    $state=[ManagerCloudStatus]::State($f.FullName)
    if ($state -ne [uint32]::MaxValue -and ($state -band 8)) { $inSync++ } else { $other++ }
   } catch { $errors++ }
  }
 }
 $missing=0; $expected=$null
 if ($JournalPath -and (Test-Path -LiteralPath $JournalPath -PathType Leaf)) {
  $rootPrefix=[IO.Path]::GetFullPath($BackupRoot).TrimEnd('\')+'\'
  $set=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
  foreach($line in [IO.File]::ReadLines($JournalPath)) {
   if (!$line.Trim()) { continue }
   $entry=$line | ConvertFrom-Json
   if ($entry.Event -notin @('BackupComplete','BackupReference')) { continue }
   foreach($path in @($entry.Version,$entry.Reference)) {
    if (!$path) { continue }
    $full=[IO.Path]::GetFullPath($path)
    if (!$full.StartsWith($rootPrefix,[StringComparison]::OrdinalIgnoreCase)) { throw 'Back-upjournaal verwijst buiten de doelmap.' }
    $null=$set.Add($full)
   }
  }
  $expected=$set.Count
  foreach($path in $set) { $null=Assert-PlainPath $path; if (![IO.File]::Exists($path)) { $missing++ } }
 }
 return [pscustomobject]@{Totaal=$total;Gesynchroniseerd=$inSync;NietBevestigd=$other;Fouten=$errors;Verwacht=$expected;Ontbrekend=$missing}
}
function Get-CloudSyncUnconfirmedSince($Old,[int]$Unconfirmed,[datetimeoffset]$Now) {
 if ($Unconfirmed -le 0) { return $null }
 $stamp=[datetimeoffset]::MinValue
 if ($Old.SyncOnbevestigd -gt 0) {
  foreach ($value in @($Old.SyncOnbevestigdSinds,$Old.SyncGecontroleerd)) {
   if ($value -is [datetime] -or $value -is [datetimeoffset]) { $stamp=[datetimeoffset]$value }
   elseif (![datetimeoffset]::TryParse([string]$value,[ref]$stamp)) { continue }
   if ($stamp -le $Now) { return $stamp.ToString('o') }
  }
 }
 return $Now.ToString('o')
}
function Test-CloudSyncLongUnconfirmed($Status,[datetimeoffset]$Now) {
 if ($Status.SyncOnbevestigd -le 0) { return $false }
 $since=Get-CloudSyncUnconfirmedSince $Status $Status.SyncOnbevestigd $Now
 return ($Now-[datetimeoffset]::Parse($since)).TotalDays -ge 2
}
function Update-CloudSyncStatus([string]$BackupRoot,[string]$StatusPath,$BackupMetadata=$null) {
 $journal=Join-Path ([IO.Path]::GetDirectoryName($StatusPath)) 'onedrive-backup.jsonl'
 $summary=Get-CloudSyncSummary $BackupRoot $journal
 $old=$null; if (Test-Path -LiteralPath $StatusPath) { $old=Get-Content -Raw -LiteralPath $StatusPath | ConvertFrom-Json }
 $now=[datetimeoffset]::Now
 $metadata=if ($BackupMetadata) {$BackupMetadata} else {$old}
 $status=[ordered]@{
  Tijd=$metadata.Tijd; Bestanden=[int]$metadata.Bestanden; Overgeslagen=[int]$metadata.Overgeslagen; OpslagBytes=[long]$metadata.OpslagBytes
  SyncOnbevestigdSinds=Get-CloudSyncUnconfirmedSince $old $summary.NietBevestigd $now
  SyncGecontroleerd=$now.ToString('o'); SyncTotaal=$summary.Totaal; SyncAantal=$summary.Gesynchroniseerd; SyncOnbevestigd=$summary.NietBevestigd; SyncFouten=$summary.Fouten; SyncVerwacht=$summary.Verwacht; SyncOntbrekend=$summary.Ontbrekend
 }
 if (Get-Command Write-CentreJson -ErrorAction SilentlyContinue) { Write-CentreJson $StatusPath $status }
 else { [IO.File]::WriteAllText($StatusPath,($status | ConvertTo-Json),[Text.UTF8Encoding]::new($false)) }
 return $summary
}
