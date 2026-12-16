#requires -Version 5.1
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
$root=Split-Path $PSScriptRoot -Parent
foreach ($module in 'VeiligeActies','Scannen','Automatisering','Centrum','Regels','OneDriveProfiel','CentrumUI','RegelsUI') {
  . (Join-Path $root "Modules\$module.ps1")
}
$fixture=Join-Path $PSScriptRoot ('centrum-ui-'+[guid]::NewGuid().ToString('N'))
$data=Join-Path $fixture 'Gegevens'
[void][IO.Directory]::CreateDirectory($data)
Write-CentreJson (Join-Path $data 'instellingen.json') @{Gepauzeerd=$false;RapportIntervalDagen=30;DuplicaatIntervalDagen=30;OrganiseerIntervalDagen=1;ExtraUitsluitingen=@()}
$owner=[Windows.Forms.Form]::new()
try {
  function Confirm-CentreDialog([string]$Title,[string[]]$Expect,[scriptblock]$Show) {
    $outcome=@{Checked=$false;Failure=''}
    $timer=[Windows.Forms.Timer]::new()
    try {
      $timer.Interval=125
      $timer.Add_Tick({
        $dialog=[Windows.Forms.Application]::OpenForms | Where-Object Text -eq $Title | Select-Object -First 1
        if (!$dialog) { return }
        $outcome.Checked=$true
        $captions=@($dialog.Controls | ForEach-Object Text)
        foreach ($text in $Expect) {
          if ($text -notin $captions) { $outcome.Failure="$Title mist $text."; break }
        }
        $dialog.Close()
      })
      $timer.Start()
      & $Show
      if (!$outcome.Checked -or $outcome.Failure) { throw ("Dialoogtest $Title mislukt. "+$outcome.Failure) }
    } finally { $timer.Dispose() }
  }
  Confirm-CentreDialog 'Automation Centre' @('Nu uitvoeren','Pauze / hervat','OneDrive offline','OneDrive online','Incidenten','Herstelstatus') { Show-AutomationCentre $owner $fixture }
  Confirm-CentreDialog 'Automatiseringsinstellingen' @('Stille modus','Vangnetinterval (minuten)','Opslaan') { Show-CentreOptions $owner $data }
  Confirm-CentreDialog 'Classificatieregels' @('Vanuit bestand','Proefweergave','Goedkeuren / aan / uit') { Show-CentreRuleList $owner $fixture }
  Confirm-CentreDialog 'Classificatieregel' @('Bronmap','Extensies, komma-gescheiden','Concept bewaren') { Show-CentreRuleDraft $owner $data }
  'Dashboardvensters voor automatisering, instellingen en regelbeheer geopend en gecontroleerd.'
} finally {
  $owner.Dispose()
  $resolved=(Resolve-Path -LiteralPath $fixture).Path
  if ([IO.Path]::GetDirectoryName($resolved) -eq $PSScriptRoot -and [IO.Path]::GetFileName($resolved) -match '^centrum-ui-[a-f0-9]{32}$') {
    Remove-Item -LiteralPath $resolved -Recurse -Force
  }
}

