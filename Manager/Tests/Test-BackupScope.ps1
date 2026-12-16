$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '..\Modules\BackupPlan.ps1')
$path=Join-Path $PSScriptRoot '..\Gegevens\OneDrive-goedkeuring.json'
$original=Get-Content -Raw -LiteralPath $path | ConvertFrom-Json
Assert-ApprovedBackupConfig $original
foreach($case in 'bron','type','doel','limiet') {
  $c=Get-Content -Raw -LiteralPath $path | ConvertFrom-Json
  switch($case) {
    'bron' { $c.Bronnen=@('C:\Windows') }
    'type' { $c.Extensies=@('.exe') }
    'doel' { $c.DoelRelatief='Ander doel' }
    'limiet' { $c.MaximumBytes=2GB }
  }
  try { Assert-ApprovedBackupConfig $c; throw 'Ongeldige scope geaccepteerd.' } catch { if ($_.Exception.Message -eq 'Ongeldige scope geaccepteerd.') { throw } }
}
'Goedgekeurde OneDrive-scope en weigering van uitbreidingen gecontroleerd.'
