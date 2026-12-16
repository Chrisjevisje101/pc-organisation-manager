#requires -Version 5.1
param(
  [Parameter(Mandatory=$true)][ValidatePattern('^[0-9a-f]{32}$')][string]$RequestId,
  [Parameter(Mandatory=$true)][ValidateRange(1,2147483647)][int]$CallerPid
)
$ErrorActionPreference='Stop'
$programFiles=[Environment]::GetFolderPath([Environment+SpecialFolder]::ProgramFiles)
$install=Join-Path $programFiles 'PC Organisation Manager Profile'
if (![Environment]::Is64BitProcess -or $PSScriptRoot -ine $install -or
    !$PSCommandPath.EndsWith('\Start-Profielwerk.ps1',[StringComparison]::OrdinalIgnoreCase)) {
  throw 'Start uitsluitend de beveiligd geïnstalleerde profielhelper.'
}
$identity=[Security.Principal.WindowsIdentity]::GetCurrent()
try {
  if (!([Security.Principal.WindowsPrincipal]::new($identity)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'De profielhelper mist haar beheerderstoken.'
  }
  $sid=$identity.User.Value
} finally { $identity.Dispose() }
$session=[Diagnostics.Process]::GetCurrentProcess().SessionId
if (!$session) { throw 'De profielhelper vereist een interactieve gebruikerssessie.' }
$env:PSModulePath=Join-Path $PSHOME 'Modules'
foreach ($module in 'Microsoft.PowerShell.Management','Microsoft.PowerShell.Utility','Microsoft.PowerShell.Security') {
  Import-Module (Join-Path $env:PSModulePath "$module\$module.psd1") -ErrorAction Stop
}
# The script can inspect its installed dependencies only below the fixed Program Files directory.
$trusted=@('S-1-5-18','S-1-5-32-544','S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464')
$write=[Security.AccessControl.FileSystemRights]::Write -bor [Security.AccessControl.FileSystemRights]::Delete -bor
  [Security.AccessControl.FileSystemRights]::DeleteSubdirectoriesAndFiles -bor [Security.AccessControl.FileSystemRights]::ChangePermissions -bor
  [Security.AccessControl.FileSystemRights]::TakeOwnership
function Assert-ProtectedAsset([string]$Path) {
  $item=Get-Item -LiteralPath $Path -Force -ErrorAction Stop
  if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Koppeling in de helperinstallatie.' }
  $acl=Get-Acl -LiteralPath $Path
  if ($acl.GetOwner([Security.Principal.SecurityIdentifier]).Value -notin $trusted) { throw 'Onverwachte eigenaar van de helperinstallatie.' }
  foreach ($ace in $acl.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier])) {
    if ($ace.AccessControlType -eq 'Allow' -and ($ace.FileSystemRights -band $write) -and $ace.IdentityReference.Value -notin $trusted) {
      throw 'Profielhelper is schrijfbaar buiten de beheerdersgrens.'
    }
  }
}
Assert-ProtectedAsset $programFiles
Assert-ProtectedAsset $install
$manifestPath=Join-Path $install 'SHA256SUMS.txt'
Assert-ProtectedAsset $manifestPath
$expected=@('Start-Profielwerk.ps1','Protocol.ps1','Kanaal.dll','Beleid.ps1','VeiligeActies.ps1','Centrum.ps1','OneDriveProfiel.ps1')
$verified=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
foreach ($line in [IO.File]::ReadLines($manifestPath,[Text.Encoding]::ASCII)) {
  if ($line -cnotmatch '^([A-F0-9]{64})  ([A-Za-z0-9.-]+)$') { throw 'Ongeldige helpermanifestregel.' }
  $hash=$Matches[1]; $name=$Matches[2]
  if ($name -cnotin $expected -or !$verified.Add($name)) { throw 'Onverwacht onderdeel in de helperinstallatie.' }
  $asset=Join-Path $install $name
  Assert-ProtectedAsset $asset
  if ((Get-FileHash -LiteralPath $asset -Algorithm SHA256).Hash -cne $hash) { throw 'Helperintegriteit wijkt af.' }
}
if ($verified.Count -ne $expected.Count) { throw 'De helperinstallatie is onvolledig.' }
foreach ($name in 'Protocol','Beleid','VeiligeActies','Centrum','OneDriveProfiel') { . (Join-Path $install "$name.ps1") }
Assert-ManagerPolicy
[void][Reflection.Assembly]::LoadFrom((Join-Path $install 'Kanaal.dll'))

$pipe=[IO.Pipes.NamedPipeClientStream]::new('.','PCOM.Profile.'+$RequestId,[IO.Pipes.PipeDirection]::InOut,
  [IO.Pipes.PipeOptions]::Asynchronous,[Security.Principal.TokenImpersonationLevel]::Identification)
try {
  $pipe.Connect(10000)
  [PcomProfileChannel]::CheckServer($pipe.SafePipeHandle,$CallerPid,$sid,$session)
  $raw=[PcomProfileChannel]::Receive($pipe,768,15000)
  if ($raw -cnotmatch '\A\{"v":[12],"id":"[0-9a-f]{32}","action":"(?:Offline|Online|Herstel)","sid":"S-[0-9-]{3,180}","session":[1-9][0-9]{0,8},"issued":"[0-9T.:+-]{20,40}"\}\z') {
    throw 'Ongeldige structuur van de profielaanvraag.'
  }
  $request=ConvertFrom-Json -InputObject $raw
  Assert-ProfileRequest $request $RequestId $sid $session ([DateTimeOffset]::UtcNow)
  $practice=$request.v -eq 1
  $approvalPath=Join-Path $install $(if ($practice) {'Praktijkvrijgave.json'} else {'Bedrijfsvrijgave.json'})
  Assert-ProtectedAsset $approvalPath
  if ((Get-Item -LiteralPath $approvalPath -Force).Length -gt 1024) { throw 'De praktijkvrijgave overschrijdt de limiet.' }
  if ($practice) { Assert-ProfilePracticeApproval (Read-CentreJson $approvalPath) $sid $request.action ([DateTimeOffset]::UtcNow) }
  else { Assert-ProfileOperationalApproval (Read-CentreJson $approvalPath) $sid (Get-FileHash -LiteralPath $manifestPath -Algorithm SHA256).Hash }
  foreach ($windowsModule in 'NetSecurity','ScheduledTasks') {
    Import-Module (Join-Path $env:PSModulePath "$windowsModule\$windowsModule.psd1") -ErrorAction Stop
  }
  $stateBase=Join-Path $install 'Status'
  Assert-ProtectedAsset $stateBase
  $state=Assert-PlainPath (Join-Path $stateBase $sid)
  if (![IO.Directory]::Exists($state)) { [void][IO.Directory]::CreateDirectory($state) }
  Assert-ProtectedAsset $state
  $requests=Assert-PlainPath (Join-Path $state 'Aanvragen')
  if (![IO.Directory]::Exists($requests)) { [void][IO.Directory]::CreateDirectory($requests) }
  Assert-ProtectedAsset $requests
  $receipt=Reserve-ProfileRequest $requests $RequestId $request.action
  try {
    $client={
      param([ValidateSet('Start','Stop')][string]$action)
      [PcomProfileChannel]::Send($pipe,('Client '+$action),5000)
      if ([PcomProfileChannel]::Receive($pipe,32,20000) -cne 'Client uitgevoerd') { throw 'Clientactie is niet bevestigd.' }
    }
    if ($request.action -ceq 'Herstel') { Set-CentreWindowsProfile $state Online -RestoreOriginal -ClientCommand $client }
    else { Set-CentreWindowsProfile $state $request.action -ClientCommand $client -Proef:$practice }
    Write-CentreJson $receipt @{Actie=$request.action;Status='Bevestigd'}
  } catch {
    Write-CentreJson $receipt @{Actie=$request.action;Status='Onbevestigd'}
    [PcomProfileChannel]::Send($pipe,'Onbevestigd',5000)
    throw
  }
  [PcomProfileChannel]::Send($pipe,'Bevestigd',5000)
} finally { $pipe.Dispose() }
