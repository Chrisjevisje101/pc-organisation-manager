#requires -Version 5.1
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
$helper=Join-Path $root 'Profielhelper'
$package=Join-Path $helper 'pakket'
. (Join-Path $root 'Modules\VeiligeActies.ps1')
. (Join-Path $helper 'Protocol.ps1')
function Expect-Rejection([scriptblock]$Action,[string]$Expected) {
  try { & $Action; throw 'De bewerking had geweigerd moeten worden.' }
  catch { if ($_.Exception.GetBaseException().Message -notlike $Expected) { throw } }
}
foreach ($line in Get-Content -LiteralPath (Join-Path $package 'SHA256SUMS.txt')) {
  $hash,$file=$line -split '  ',2
  if ((Get-FileHash -LiteralPath (Join-Path $package $file)).Hash -cne $hash) { throw 'Onjuiste pakkethash.' }
}
$admin=[Security.Principal.SecurityIdentifier]::new('S-1-5-32-544')
$users=[Security.Principal.SecurityIdentifier]::new('S-1-5-32-545')
$acl=[Security.AccessControl.DirectorySecurity]::new()
$acl.SetOwner($admin)
$acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($users,'ReadAndExecute','Allow'))
if (!(Test-ProfileTrustedAcl $acl)) { throw 'Leesrecht werd ten onrechte geweigerd.' }
$acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($users,'Modify','Allow'))
if (Test-ProfileTrustedAcl $acl) { throw 'Schrijfrecht van gewone gebruikers is toegelaten.' }

$source=Join-Path $PSScriptRoot ('profieltest-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($source)
$identity=[Security.Principal.WindowsIdentity]::GetCurrent()
$peer=[Diagnostics.Process]::GetCurrentProcess()
$sid=$identity.User.Value
$session=$peer.SessionId
$id=[guid]::NewGuid().ToString('N')
$now=[DateTimeOffset]::UtcNow
$request=[pscustomobject]@{v=1;id=$id;action='Offline';sid=$sid;session=$session;issued=$now.ToString('o')}
Assert-ProfileRequest $request $id $sid $session $now
Expect-Rejection { Assert-ProfileRequest $request $id 'S-1-5-18' $session $now } '*sessie gebonden*'
Expect-Rejection { Assert-ProfileRequest $request $id $sid ($session+1) $now } '*sessie gebonden*'
Expect-Rejection { Assert-ProfileRequest $request $id $sid $session ($now.AddMinutes(3)) } '*verlopen*'
$request.action='.\Start.ps1'
Expect-Rejection { Assert-ProfileRequest $request $id $sid $session $now } '*sessie gebonden*'
$request.action='Offline'
$approval=[pscustomobject]@{v=1;sid=$sid;actions=@('Offline','Herstel');until=$now.AddMinutes(30).ToString('o')}
Assert-ProfilePracticeApproval $approval $sid 'Offline' $now
Expect-Rejection { Assert-ProfileOperationalApproval $approval $sid ('A'*64) } '*niet operationeel vrijgegeven*'
$operational=[pscustomobject]@{v=2;sid=$sid;manifest=('A'*64)}
Assert-ProfileOperationalApproval $operational $sid ('A'*64)
Expect-Rejection { Assert-ProfileOperationalApproval $operational $sid ('B'*64) } '*niet operationeel vrijgegeven*'
Expect-Rejection { Assert-ProfileOperationalApproval $operational 'S-1-5-18' ('A'*64) } '*niet operationeel vrijgegeven*'
$request.v=2
Assert-ProfileRequest $request $id $sid $session $now
$request.v=3
Expect-Rejection { Assert-ProfileRequest $request $id $sid $session $now } '*sessie gebonden*'
Expect-Rejection { Assert-ProfilePracticeApproval $approval $sid 'Online' $now } '*praktijkvrijgave*'
Expect-Rejection { Assert-ProfilePracticeApproval $approval $sid 'Offline' $now.AddHours(1) } '*praktijkvrijgave*'
$receipt=Reserve-ProfileRequest $source $id 'Offline'
Expect-Rejection { Reserve-ProfileRequest $source $id 'Offline' } '*al vastgelegd*'
if ((Get-Content -Raw -LiteralPath $receipt | ConvertFrom-Json).Status -ne 'Gereserveerd') { throw 'Aanvraagbewijs ontbreekt.' }
Expect-Rejection { & (Join-Path $package 'Start-Profielwerk.ps1') -RequestId $id -CallerPid $PID } '*beveiligd geïnstalleerde profielhelper*'

[void][Reflection.Assembly]::LoadFrom((Join-Path $package 'Kanaal.dll'))
$name='PCOM.Profile.Test.'+$id
$server=[IO.Pipes.NamedPipeServerStream]::new($name,[IO.Pipes.PipeDirection]::InOut,1,
  [IO.Pipes.PipeTransmissionMode]::Byte,[IO.Pipes.PipeOptions]::Asynchronous)
$client=[IO.Pipes.NamedPipeClientStream]::new('.',$name,[IO.Pipes.PipeDirection]::InOut,
  [IO.Pipes.PipeOptions]::Asynchronous,[Security.Principal.TokenImpersonationLevel]::Identification)
try {
  $wait=$server.BeginWaitForConnection($null,$null)
  $client.Connect(3000)
  $server.EndWaitForConnection($wait)
  [PcomProfileChannel]::CheckServer($client.SafePipeHandle,$PID,$sid,$session)
  Expect-Rejection { [PcomProfileChannel]::CheckServer($client.SafePipeHandle,$PID,'S-1-5-18',$session) } '*dezelfde gebruiker*'
  Expect-Rejection { [PcomProfileChannel]::CheckServer($client.SafePipeHandle,($PID+1),$sid,$session) } '*Onverwachte server*'
  [PcomProfileChannel]::CheckClient($server.SafePipeHandle,$peer)
  $buffer=New-Object byte[] 6
  $read=$server.ReadAsync($buffer,0,$buffer.Length)
  [PcomProfileChannel]::Send($client,'Proef',3000)
  if (!$read.Wait(3000) -or $read.Result -ne $buffer.Length -or
      [Text.Encoding]::UTF8.GetString($buffer).TrimEnd([char]10) -cne 'Proef') { throw 'Kanaalbericht wijkt af.' }
  $long=[Text.Encoding]::UTF8.GetBytes('Te lang'+[char]10)
  $write=$client.WriteAsync($long,0,$long.Length)
  Expect-Rejection { [PcomProfileChannel]::Receive($server,3,3000) } '*overschrijdt*'
} finally { $client.Dispose(); $server.Dispose(); $identity.Dispose(); $peer.Dispose() }
"Profielhelperfixture geslaagd: $source"
