$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '..\Modules\Beleid.ps1')
$ok=@([pscustomobject]@{Scope='CurrentUser';ExecutionPolicy='Undefined'},[pscustomobject]@{Scope='Process';ExecutionPolicy='RemoteSigned'})
Assert-ManagerPolicy $ok
foreach($level in 'AllSigned','Restricted') {
  $strict=@([pscustomobject]@{Scope='CurrentUser';ExecutionPolicy=$level})
  try { Assert-ManagerPolicy $strict; throw 'Strenger beleid is genegeerd.' } catch { if ($_.Exception.Message -eq 'Strenger beleid is genegeerd.') { throw } }
}
'Expliciet strenger uitvoeringsbeleid wordt gerespecteerd.'
