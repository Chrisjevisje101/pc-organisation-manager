# Shared safety primitives. Never follow reparse points, even in ancestors.
function Test-AllowedCloudReparse([string]$Path) {
  if (!$script:ManagerAllowedCloudRoot) { return $false }
  $base=[IO.Path]::GetFullPath($script:ManagerAllowedCloudRoot).TrimEnd('\')
  $full=[IO.Path]::GetFullPath($Path).TrimEnd('\')
  if (!$full.Equals($base,[StringComparison]::OrdinalIgnoreCase) -and !$full.StartsWith($base+'\',[StringComparison]::OrdinalIgnoreCase)) { return $false }
  if (!('ManagerReparse' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class ManagerReparse {
  [StructLayout(LayoutKind.Sequential)] struct FileTime { public uint low; public uint high; }
  [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)]
  struct FindData { public uint attributes; public FileTime creation; public FileTime access; public FileTime write; public uint sizeHigh; public uint sizeLow; public uint tag; public uint reserved; [MarshalAs(UnmanagedType.ByValTStr,SizeConst=260)] public string name; [MarshalAs(UnmanagedType.ByValTStr,SizeConst=14)] public string shortName; }
  [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)] static extern IntPtr FindFirstFile(string path,out FindData data);
  [DllImport("kernel32.dll")] static extern bool FindClose(IntPtr handle);
  public static bool IsCloud(string path) { FindData data; IntPtr h=FindFirstFile(path,out data); if (h==new IntPtr(-1)) throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error()); try { return (data.tag & 0xFFFF0FFFu)==0x9000001Au; } finally { FindClose(h); } }
}
'@
  }
  return [ManagerReparse]::IsCloud($full)
}
function Assert-PlainPath([string]$Path) {
  $full = [IO.Path]::GetFullPath($Path)
  $current = $full
  $components=[Collections.Generic.List[string]]::new()
  while ($current) {
    $components.Add($current)
    $parent = [IO.Path]::GetDirectoryName($current.TrimEnd('\'))
    if (!$parent -or $parent -eq $current) { break }
    $current = $parent
  }
  $components.Reverse()
  foreach($component in $components) {
    try { $item=Get-Item -LiteralPath $component -Force -ErrorAction Stop }
    catch [System.Management.Automation.ItemNotFoundException] { continue }
    if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -and !(Test-AllowedCloudReparse $component)) { throw "Koppeling uitgesloten: $component" }
  }
  return $full
}
function Get-CheckedHash([string]$Path) {
  $full = Assert-PlainPath $Path
  $before = Get-Item -LiteralPath $full -Force -ErrorAction Stop
  if ($before.PSIsContainer -or (([int64]$before.Attributes) -band 0x00441000)) { throw 'Geen lokaal beschikbaar regulier bestand.' }
  $size = $before.Length; $stamp = $before.LastWriteTimeUtc.Ticks
  $hash = (Get-FileHash -LiteralPath $full -Algorithm SHA256 -ErrorAction Stop).Hash
  $after = Get-Item -LiteralPath $full -Force -ErrorAction Stop
  if ($after.Length -ne $size -or $after.LastWriteTimeUtc.Ticks -ne $stamp) { throw 'Bestand is tijdens de controle gewijzigd.' }
  return $hash
}
function Write-Journal([string]$Path, $Record) {
  $line = $Record | ConvertTo-Json -Compress -Depth 8
  $bytes=[Text.UTF8Encoding]::new($false).GetBytes($line+[Environment]::NewLine)
  $file=[IO.File]::Open((Assert-PlainPath $Path),'Append','Write','Read')
  try { $file.Write($bytes,0,$bytes.Length); $file.Flush($true) }
  finally { $file.Dispose() }
}
function Assert-ManagerWriteCapacity([string]$Path,[long]$Bytes,[long]$Limit) {
  if ($Bytes -lt 0 -or $Bytes -gt $Limit) { throw 'De bewerking overschrijdt de uitvoerlimiet.' }
  $drive=[IO.DriveInfo]::new([IO.Path]::GetPathRoot((Assert-PlainPath $Path)))
  if (!$drive.IsReady -or $drive.AvailableFreeSpace -lt ($Bytes+128MB)) { throw 'Onvoldoende vrije ruimte voor de bewerking en de lokale reserve.' }
}
function Invoke-VerifiedMove([string]$Source, [string]$Destination, [string]$Backup, [string]$Journal,$Expected=$null) {
  $Source = Assert-PlainPath $Source; $Destination = Assert-PlainPath $Destination; $Backup = Assert-PlainPath $Backup
  if (![IO.File]::Exists($Source)) { throw 'Bron ontbreekt.' }
  if ([IO.File]::Exists($Destination) -or [IO.Directory]::Exists($Destination)) { throw 'Doel bestaat al.' }
  if ([IO.File]::Exists($Backup) -or [IO.Directory]::Exists($Backup)) { throw 'Back-updoel bestaat al.' }
  if (!(Test-Path -LiteralPath ([IO.Path]::GetDirectoryName($Destination)) -PathType Container) -or !(Test-Path -LiteralPath ([IO.Path]::GetDirectoryName($Backup)) -PathType Container)) { throw 'Doelmap of back-upmap ontbreekt.' }
  $handle=[IO.File]::Open($Source,'Open','Read',([IO.FileShare]::Read -bor [IO.FileShare]::Delete))
  try {
  if ($Expected) {
    $metadata=Get-Item -LiteralPath $Source -Force -ErrorAction Stop
    if ($metadata.Length -ne $Expected.Size -or $metadata.LastWriteTimeUtc.Ticks -ne $Expected.Ticks -or
        ($Expected.Creation -and $metadata.CreationTimeUtc.Ticks -ne $Expected.Creation)) {
      throw 'Bron gewijzigd vóór de verplaatsing.'
    }
  }
  $hash = Get-CheckedHash $Source
  if ($script:ManagerBlockedHashes -and $script:ManagerBlockedHashes.Contains($hash)) { if ((Get-Command Register-ManagerBlockedPath -ErrorAction SilentlyContinue) -and $script:ManagerPrivacyAppendPath) { Register-ManagerBlockedPath $Source }; throw 'Bestand is opgenomen in de privacyuitsluitingen.' }
  $streams = @(Get-Item -LiteralPath $Source -Stream * -ErrorAction Stop | Where-Object { $_.Stream -ne ':$DATA' })
  if ($streams.Count) { throw 'Extra gegevensstromen vereisen afzonderlijke verwerking.' }
  $bytes=$handle.Length
  Assert-ManagerWriteCapacity $Backup ($bytes+64KB) 1GB
  Assert-ManagerWriteCapacity $Journal 64KB 1MB
  if ([IO.Path]::GetPathRoot($Source) -ine [IO.Path]::GetPathRoot($Destination)) {
    $targetBudget=$bytes+64KB
    if ([IO.Path]::GetPathRoot($Backup) -ieq [IO.Path]::GetPathRoot($Destination)) { $targetBudget+=$bytes }
    Assert-ManagerWriteCapacity $Destination $targetBudget 1GB
  }
  Write-Journal $Journal @{ Event='BackupIntent'; Source=$Source; Destination=$Destination; Backup=$Backup; Hash=$hash; Time=(Get-Date).ToString('o') }
  [IO.File]::Copy($Source,$Backup,$false)
  if ((Get-CheckedHash $Backup) -ne $hash -or (Get-CheckedHash $Source) -ne $hash) { throw 'Back-up of bron wijkt af; verplaatsing gestopt.' }
  Write-Journal $Journal @{ Event='MoveIntent'; Source=$Source; Destination=$Destination; Backup=$Backup; Hash=$hash; Time=(Get-Date).ToString('o') }
  [IO.File]::Move($Source,$Destination)
  if ((Get-CheckedHash $Destination) -ne $hash) { throw 'Doel wijkt af; handmatige controle vereist.' }
  Write-Journal $Journal @{ Event='MoveComplete'; Source=$Source; Destination=$Destination; Backup=$Backup; Hash=$hash; Time=(Get-Date).ToString('o') }
  } finally { $handle.Dispose() }
}
function Undo-VerifiedMove($Record, [string]$Journal) {
  if ($Record.Event -ne 'MoveComplete') { throw 'Geen afgeronde verplaatsing.' }
  $source = Assert-PlainPath $Record.Source; $destination = Assert-PlainPath $Record.Destination; $backup = Assert-PlainPath $Record.Backup
  if ([IO.File]::Exists($source) -or [IO.Directory]::Exists($source)) { throw 'Oorspronkelijk pad is bezet.' }
  if ((Get-CheckedHash $destination) -ne $Record.Hash -or (Get-CheckedHash $backup) -ne $Record.Hash) { throw 'Doel of back-up gewijzigd; rollback gestopt.' }
  Assert-ManagerWriteCapacity $Journal 64KB 1MB
  if ([IO.Path]::GetPathRoot($source) -ine [IO.Path]::GetPathRoot($destination)) {
    Assert-ManagerWriteCapacity $source ((Get-Item -LiteralPath $destination -Force).Length) 1GB
  }
  Write-Journal $Journal @{ Event='RollbackIntent'; Source=$source; Destination=$destination; Hash=$Record.Hash; Time=(Get-Date).ToString('o') }
  [IO.File]::Move($destination,$source)
  if ((Get-CheckedHash $source) -ne $Record.Hash) { throw 'Rollback wijkt af; handmatige controle vereist.' }
  Write-Journal $Journal @{ Event='RollbackComplete'; Source=$source; Destination=$destination; Hash=$Record.Hash; Time=(Get-Date).ToString('o') }
}
