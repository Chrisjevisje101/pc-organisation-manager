function Initialize-ManagerTelemetry {
  if ('ManagerTelemetry' -as [type]) { return }
  Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class ManagerTelemetry {
  [StructLayout(LayoutKind.Sequential)] public struct MemoryStatus { public uint Length; public uint Load; public ulong TotalPhysical; public ulong AvailablePhysical; public ulong TotalPageFile; public ulong AvailablePageFile; public ulong TotalVirtual; public ulong AvailableVirtual; public ulong AvailableExtendedVirtual; }
  [DllImport("kernel32.dll", SetLastError=true)] public static extern bool GlobalMemoryStatusEx(ref MemoryStatus status);
  [DllImport("kernel32.dll", SetLastError=true)] public static extern bool GetSystemTimes(out long idle, out long kernel, out long user);
}
'@
}
function Get-ManagerCpuLoad {
  Initialize-ManagerTelemetry
  $i1=0L; $k1=0L; $u1=0L; $i2=0L; $k2=0L; $u2=0L
  if (![ManagerTelemetry]::GetSystemTimes([ref]$i1,[ref]$k1,[ref]$u1)) { throw 'Systeemtijden niet beschikbaar.' }
  Start-Sleep -Milliseconds 250
  if (![ManagerTelemetry]::GetSystemTimes([ref]$i2,[ref]$k2,[ref]$u2)) { throw 'Systeemtijden niet beschikbaar.' }
  $total=($k2-$k1)+($u2-$u1)
  if ($total -le 0) { throw 'Geen geldig CPU-meetinterval.' }
  return (100*(1-($i2-$i1)/$total))
}
function Get-ManagerDiagnostics {
  $out = [Collections.Generic.List[string]]::new()
  $out.Add('DIAGNOSTIEK — alleen uitlezen')
  try {
    $out.Add(('CPU: actuele belasting {0:N1}% (korte momentopname)' -f (Get-ManagerCpuLoad)))
  } catch { $out.Add('CPU: niet beschikbaar (' + $_.Exception.Message + ')') }
  try {
    Initialize-ManagerTelemetry; $m=New-Object 'ManagerTelemetry+MemoryStatus'; $m.Length=[Runtime.InteropServices.Marshal]::SizeOf($m)
    if (![ManagerTelemetry]::GlobalMemoryStatusEx([ref]$m)) { throw 'geheugenstatus niet beschikbaar' }
    $out.Add(('RAM: vrij {0:N1} GB van {1:N1} GB' -f ($m.AvailablePhysical/1GB),($m.TotalPhysical/1GB)))
  } catch { $out.Add('RAM: niet beschikbaar (' + $_.Exception.Message + ')') }
  try { $disks=@(Get-PhysicalDisk -ErrorAction Stop); if (!$disks.Count) { throw 'geen gegevens' }; foreach($d in $disks) { $out.Add(('Schijf: {0}; gezondheid: {1}; status: {2}' -f $d.FriendlyName,$d.HealthStatus,($d.OperationalStatus -join ', '))) } } catch { $out.Add('Schijfgezondheid: niet beschikbaar (' + $_.Exception.Message + ')') }
  try { $smart=@(Get-CimInstance -Namespace root\wmi -ClassName MSStorageDriver_FailurePredictStatus -ErrorAction Stop); if (!$smart.Count) { throw 'geen gegevens' }; foreach($s in $smart) { $out.Add(('SMART voorspellingswaarschuwing: {0}' -f $s.PredictFailure)) } } catch { $out.Add('SMART: niet beschikbaar (' + $_.Exception.Message + ')') }
  try { $temps=@(Get-CimInstance -Namespace root\wmi -ClassName MSAcpi_ThermalZoneTemperature -ErrorAction Stop); if (!$temps.Count) { throw 'geen gegevens' }; foreach($t in $temps) { $out.Add(('Temperatuurzone: {0:N1} °C (niet noodzakelijk CPU)' -f (($t.CurrentTemperature/10)-273.15))) } } catch { $out.Add('Temperatuur: niet beschikbaar (' + $_.Exception.Message + ')') }
  foreach($key in 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run','HKLM:\Software\Microsoft\Windows\CurrentVersion\Run') {
    try {
      $obj=Get-ItemProperty -LiteralPath $key -ErrorAction Stop
      $approval=if ($key.StartsWith('HKCU:')) { 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run' } else { 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run' }
      $names=@($obj.PSObject.Properties | Where-Object Name -NotMatch '^PS' | ForEach-Object {
        $name=$_.Name; $status='status onbekend'
        try { $bytes=Get-ItemPropertyValue -LiteralPath $approval -Name $name -ErrorAction Stop; if ($bytes[0] -eq 2) { $status='ingeschakeld' } elseif ($bytes[0] -eq 3) { $status='uitgeschakeld' } } catch {}
        '{0} ({1})' -f $name,$status
      })
      $out.Add(('Geregistreerde Run-items {0}: {1}' -f $key,($names -join ', ')))
    } catch { $out.Add(('Geregistreerde Run-items {0}: niet beschikbaar' -f $key)) }
  }
  try {
    $auto=New-Object -ComObject Microsoft.Update.AutoUpdate -ErrorAction Stop
    $out.Add('Windows Update laatste geslaagde controle: '+$auto.Results.LastSearchSuccessDate)
    $out.Add('Windows Update laatste geslaagde installatie: '+$auto.Results.LastInstallationSuccessDate)
  } catch { $out.Add('Windows Update status: niet beschikbaar (' + $_.Exception.Message + ')') }
  try { $out.Add('Herstart gemeld door Windows Update: '+(Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired' -ErrorAction Stop)) } catch { $out.Add('Windows Update herstartstatus: niet beschikbaar') }
  try { $updates=@(Get-HotFix -ErrorAction Stop | Sort-Object InstalledOn -Descending | Select-Object -First 3); if (!$updates.Count) { throw 'geen gegevens' }; $out.Add('Recent geregistreerde updates: ' + (($updates | ForEach-Object { $_.HotFixID }) -join ', ') + '. Dit is geen volledige updatestatus.') } catch { $out.Add('Updategeschiedenis: niet beschikbaar (' + $_.Exception.Message + ')') }
  try { $events=@(Get-WinEvent -FilterHashtable @{LogName='System'; Level=2; StartTime=(Get-Date).AddDays(-7)} -MaxEvents 10 -ErrorAction Stop); $out.Add(('Systeemfouten laatste 7 dagen (maximaal 10): {0}' -f $events.Count)); foreach($e in $events) { $out.Add(('{0:yyyy-MM-dd HH:mm} | {1} | ID {2}' -f $e.TimeCreated,$e.ProviderName,$e.Id)) } } catch { $out.Add('Systeemfouten: niet beschikbaar of geen resultaten (' + $_.Exception.Message + ')') }
  return ($out -join "`r`n")
}
