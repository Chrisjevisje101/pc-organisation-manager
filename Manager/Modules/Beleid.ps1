function Assert-ManagerPolicy($Policies=$null) {
  if ($null -eq $Policies) {
    $manifest=Join-Path $PSHOME 'Modules\Microsoft.PowerShell.Security\Microsoft.PowerShell.Security.psd1'
    try {
      Import-Module -Name $manifest -ErrorAction Stop
      $Policies=@(Get-ExecutionPolicy -List -ErrorAction Stop)
    } catch { throw 'Het Windows PowerShell-beleid is niet betrouwbaar uitleesbaar. De taak is gestopt.' }
  }
  foreach($entry in $Policies) {
    if ([string]$entry.Scope -ne 'Process' -and [string]$entry.ExecutionPolicy -in @('Restricted','AllSigned')) {
      throw 'Een expliciet strenger PowerShell-beleid verhindert deze lokale taak. Geen beleid of machtiging is gewijzigd.'
    }
  }
}
