#requires -Version 5.1
param([switch]$Native)
$ErrorActionPreference='Stop'
$source=Split-Path $PSScriptRoot
$fixture=Join-Path $PSScriptRoot ('proef\bediening-'+[guid]::NewGuid().ToString('N'))
$root=Join-Path $fixture 'Manager'
$data=Join-Path $root 'Gegevens'
foreach ($directory in @($data,(Join-Path $root 'Modules'),(Join-Path $root 'Rapporten'),(Join-Path $root 'WebView2\app'),
        (Join-Path $fixture 'Bestanden\Downloads'),(Join-Path $fixture 'Bestanden\Inbox'),(Join-Path $fixture 'Bestanden\Doel'))) {
    [void][IO.Directory]::CreateDirectory($directory)
}
foreach ($name in 'Beleid','VeiligeActies','Automatisering','Centrum','CentrumTaken','Regels','Scannen','BackupPlan','OneDriveProfiel',
        'OneDriveStatus','Diagnostiek','Opslagadvies','RegelsUI','CentrumUI','InstellingenUI','DashboardUI','Organiseren','VersieBackup') {
    Copy-Item -LiteralPath (Join-Path $source "Modules\$name.ps1") -Destination (Join-Path $root 'Modules')
}
foreach ($name in 'Onderhoud.ps1','ScanWerk.ps1','Manager.ps1','Duplicaten.ps1','Start-Manager.cmd','HerstelWerk.ps1','OrganiseerWerk.ps1') {
    Copy-Item -LiteralPath (Join-Path $source $name) -Destination $root
}
foreach ($name in 'Read-ManagerData.ps1','Write-ManagerData.ps1') {
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot $name) -Destination (Join-Path $root 'WebView2')
}
$fixtureFiles=Join-Path $fixture 'Bestanden'
$escaped=$fixtureFiles.Replace("'", "''")
@"
function Get-CentreRuleScope {
    [pscustomobject]@{Sources=@('$escaped\Downloads','$escaped\Inbox');Destination='$escaped'}
}
"@ | Add-Content -LiteralPath (Join-Path $root 'Modules\Regels.ps1') -Encoding UTF8
@'
function Initialize-ManagerPrivacy([string]$ManagerRoot) {
    $script:ManagerBlockedPaths=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $script:ManagerBlockedHashes=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $script:ManagerExclude='(?!)'
}
'@ | Add-Content -LiteralPath (Join-Path $root 'Modules\Scannen.ps1') -Encoding UTF8
# Force the copied scan worker to enumerate only the generated files.
$copiedScan=Join-Path $root 'ScanWerk.ps1'
$scan=[IO.File]::ReadAllText($copiedScan)
$fixedRootLine=($scan -split '\r?\n' | Where-Object { $_ -match '^  if \(!\$Roots\) \{ \$Roots=@\(' })
if (@($fixedRootLine).Count -ne 1) { throw 'Onverwachte scaninvoer.' }
$scan=$scan.Replace($fixedRootLine, ('  $Roots=@(''{0}\Downloads'')' -f $escaped))
[IO.File]::WriteAllText($copiedScan,$scan,[Text.UTF8Encoding]::new($true))
$copiedManager=Join-Path $root 'Manager.ps1'
$manager=[IO.File]::ReadAllText($copiedManager)
$manager=$manager.Replace('Proposals $downloads', "Proposals '$escaped\Downloads'").Replace(
    "Proposals 'C:\Data\00 - Inbox'", "Proposals '$escaped\Inbox'")
[IO.File]::WriteAllText($copiedManager,$manager,[Text.UTF8Encoding]::new($true))
$config=Join-Path $data 'instellingen.json'
$centre=Join-Path $data 'centrum.json'
$state=Join-Path $data 'centrum-status.json'
function Write-FixtureJson($Path,$Value) { $Value | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $Path -Encoding UTF8 }
Write-FixtureJson $config @{Gepauzeerd=$false;RapportIntervalDagen=30;DuplicaatIntervalDagen=30;OrganiseerIntervalDagen=1;
    AutomatischeDuplicaatScan=$false;AutomatischMedia=$true;ExtraUitsluitingen=@()}
Write-FixtureJson $centre @{Rapport=$false;CloudBackup=$false;Meldingen=$false;Stil=$false;AccuUitstellen=$false;CpuGrens=101}
$time=[datetimeoffset]::Now
Write-FixtureJson $state @{
    Regels=@{Laatste=$time.ToString('o');Geslaagd=$time.ToString('o');Volgende='';Status='Gereed';Pogingen=0;Resultaat='Test'}
    Zelfcontrole=@{Laatste=$time.ToString('o');Geslaagd=$time.ToString('o');Volgende='';Status='Gereed';Pogingen=0;Resultaat='Test'}
    Organiseren=@{Laatste=$time.ToString('o');Geslaagd=$time.ToString('o');Volgende='';Status='Gereed';Pogingen=0;Resultaat='Test'}
}
foreach ($name in 'a.pdf','b.pdf') { [IO.File]::WriteAllText((Join-Path $fixtureFiles "Downloads\$name"),'synthetische scaninhoud') }
$sha=(Get-FileHash -LiteralPath (Join-Path $fixtureFiles 'Downloads\a.pdf')).Hash
$ps51=Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$worker=Join-Path $root 'WebView2\Write-ManagerData.ps1'
function Send-FixtureAction($Action,$ArgsObject=@{},$Id=[guid]::NewGuid().ToString()) {
    $message=@{id=$Id;action=$Action;args=$ArgsObject} | ConvertTo-Json -Compress
    $result=$message | & $ps51 -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File $worker
    $result | ConvertFrom-Json
}
function Expect-FixtureStatus($Expected,$Result) {
    if ($Result.status -cne $Expected) { throw "Verwacht $Expected. Ontvangen: $($Result | ConvertTo-Json -Compress)" }
}
if ($Native) {
    . (Join-Path $root 'Modules\VeiligeActies.ps1')
    . (Join-Path $root 'Modules\VersieBackup.ps1')
    # Keep the canonical 134-character reference below the Windows PowerShell path limit.
    $syntheticCloud=Join-Path $PSScriptRoot ('proef\cl-'+[guid]::NewGuid().ToString('N').Substring(0,12))
    $syntheticArchive=Join-Path $syntheticCloud 'PC Organisation Manager Back-up'
    [void][IO.Directory]::CreateDirectory($syntheticArchive)
    $syntheticSource=Join-Path $fixtureFiles 'Doel\versie-bron.txt'
    [IO.File]::WriteAllText($syntheticSource,'synthetische herstelversie')
    $null=Save-BackupVersion $syntheticSource $syntheticArchive (Join-Path $data 'onedrive-backup.jsonl') 1MB 1MB
    $approvalMock=@'
function Get-CentreLocalCloudRoot { '__CLOUD__' }
function Assert-ApprovedBackupConfig($Config) {
    if ($Config.Bronnen.Count -ne 1 -or $Config.Bronnen[0] -cne '__FIXTURE__\Doel' -or
        $Config.DoelRelatief -cne 'PC Organisation Manager Back-up' -or $Config.MaximumBytes -ne 1048576) {
        throw 'Proefgoedkeuring valt buiten de afgeschermde map.'
    }
}
'@
    $approvalMock=$approvalMock.Replace('__FIXTURE__',$escaped).Replace('__CLOUD__',$syntheticCloud.Replace("'","''"))
    Add-Content -LiteralPath (Join-Path $root 'Modules\BackupPlan.ps1') -Value $approvalMock -Encoding UTF8
    $single=Join-Path $fixtureFiles 'Downloads\a.pdf'
    [IO.File]::SetCreationTimeUtc($single,[datetime]::UtcNow.AddMinutes(-3))
    [IO.File]::SetLastWriteTimeUtc($single,[datetime]::UtcNow.AddMinutes(-2))
    [void][IO.Directory]::CreateDirectory((Join-Path $fixtureFiles 'Inbox\Downloads\Media'))
    $media=Join-Path $fixtureFiles 'Downloads\media-synthetisch.mp4'
    [IO.File]::WriteAllText($media,'synthetische media-inhoud')
    [IO.File]::SetCreationTimeUtc($media,[datetime]::UtcNow.AddHours(-2))
    [IO.File]::SetLastWriteTimeUtc($media,[datetime]::UtcNow.AddHours(-2))
    $batch=[guid]::NewGuid().ToString('N')
    $batchBackup=Join-Path $data "backups\$batch"
    [void][IO.Directory]::CreateDirectory($batchBackup)
    $synthetic=Join-Path $fixtureFiles 'Downloads\rollback-synthetisch.pdf'
    $moved=Join-Path $fixtureFiles 'Doel\rollback-synthetisch.pdf'
    [IO.File]::WriteAllText($synthetic,'synthetische batchinhoud')
    Invoke-VerifiedMove $synthetic $moved (Join-Path $batchBackup 'rollback-synthetisch.pdf') (Join-Path $data "acties-$batch.jsonl")
    $build=Join-Path $PSScriptRoot 'proef'
    $app=Join-Path $root 'WebView2\app'
    foreach ($name in 'PCOrganisationManager.Test.exe','PCOrganisationManager.Test.exe.config','Microsoft.Web.WebView2.Core.dll',
            'Microsoft.Web.WebView2.WinForms.dll','Newtonsoft.Json.dll','WebView2Loader.dll') {
        Copy-Item -LiteralPath (Join-Path $build $name) -Destination $app
    }
    [IO.File]::WriteAllText((Join-Path $app 'bediening-fixture.txt'),(Join-Path $fixtureFiles 'Doel'))
    $exe=Join-Path $app 'PCOrganisationManager.Test.exe'
    $process=Start-Process -FilePath $exe -PassThru
    "Fixture: $fixture"
    "Native proces: $($process.Id)"
    return
}
Expect-FixtureStatus saved (Send-FixtureAction 'automation.pause')
Expect-FixtureStatus saved (Send-FixtureAction 'automation.resume')
Expect-FixtureStatus saved (Send-FixtureAction 'automation.pause')
Expect-FixtureStatus rejected (Send-FixtureAction 'settings.save' @{key='AutomatischMedia';before=$true;value=$true})
Expect-FixtureStatus saved (Send-FixtureAction 'settings.save' @{key='AutomatischMedia';before=$true;value=$false})
Expect-FixtureStatus saved (Send-FixtureAction 'automation.resume')
Expect-FixtureStatus saved (Send-FixtureAction 'automation.stop')
Expect-FixtureStatus rejected (Send-FixtureAction 'settings.save' @{key='RapportIntervalDagen';before=30;value=366})
Expect-FixtureStatus saved (Send-FixtureAction 'settings.save' @{key='RapportIntervalDagen';before=30;value=42})
Expect-FixtureStatus rejected (Send-FixtureAction 'settings.save' @{key='RapportIntervalDagen';before=30;value=43})
Expect-FixtureStatus saved (Send-FixtureAction 'settings.save' @{key='MinimumVrijMiB';before=2048;value=3000})
Expect-FixtureStatus rejected (Send-FixtureAction 'task.report' @{path='verboden'})
Expect-FixtureStatus rejected (Send-FixtureAction 'task.backup')
Expect-FixtureStatus rejected (Send-FixtureAction 'rule.draft' @{title='Fixture';source=0;target='C:\Windows';pattern='*.pdf';priority=1})
Expect-FixtureStatus saved (Send-FixtureAction 'rule.draft' @{title='Fixture';source=0;target=(Join-Path $fixtureFiles 'Doel');pattern='*.pdf';priority=1})
$rule=(Get-Content -Raw -LiteralPath (Join-Path $data 'regels.json') | ConvertFrom-Json).Regels[0]
if ($rule.Aan -ne $false -or $rule.Goedgekeurd -ne $false) { throw 'Concept is actief.' }
$configLock=[IO.File]::Open((Join-Path $data 'instellingen.lock'),'OpenOrCreate','ReadWrite','None')
try { Expect-FixtureStatus busy (Send-FixtureAction 'automation.resume') }
finally { $configLock.Dispose() }
$id=[guid]::NewGuid().ToString()
Expect-FixtureStatus queued (Send-FixtureAction 'task.duplicates' @{} $id)
Expect-FixtureStatus duplicate (Send-FixtureAction 'task.duplicates' @{} $id)
Expect-FixtureStatus duplicate (Send-FixtureAction 'task.duplicates')
Expect-FixtureStatus queued (Send-FixtureAction 'task.hashes')
Expect-FixtureStatus queued (Send-FixtureAction 'task.storage')
Expect-FixtureStatus queued (Send-FixtureAction 'task.report')
& $ps51 -NoProfile -ExecutionPolicy RemoteSigned -File (Join-Path $root 'Onderhoud.ps1')
if (!(Test-Path -LiteralPath (Join-Path $data 'wachtrij\Duplicaten.json'))) { throw 'Gepauzeerde taak verloren.' }
Expect-FixtureStatus saved (Send-FixtureAction 'automation.resume')
& $ps51 -NoProfile -ExecutionPolicy RemoteSigned -File (Join-Path $root 'Onderhoud.ps1')
if ($LASTEXITCODE) { throw 'Uitvoering uit de fixturewachtrij is mislukt.' }
Expect-FixtureStatus duplicate (Send-FixtureAction 'task.duplicates' @{} $id)
$stored=Get-Content -Raw -LiteralPath $state | ConvertFrom-Json
foreach ($task in 'Duplicaten','Hashes','OpslagArchief','Rapport') {
    if ($stored.$task.Status -ne 'Gereed' -or !$stored.$task.Geslaagd) { throw "Taak ${task}: $($stored.$task.Resultaat)" }
    if (Test-Path -LiteralPath (Join-Path $data "wachtrij\$task.json")) { throw "Marker $task bleef staan." }
}
if (@(Get-ChildItem -LiteralPath (Join-Path $root 'Rapporten') -Filter 'Onderhoud-*.txt' -File).Count -ne 1) {
    throw 'Het lokale maandrapport ontbreekt of is dubbel uitgevoerd.'
}
. (Join-Path $root 'Modules\VeiligeActies.ps1')
. (Join-Path $root 'Modules\Automatisering.ps1')
. (Join-Path $root 'Modules\Centrum.ps1')
if (((Get-CentreStatusText $data) -join "`n") -notmatch 'Rapport \| Gereed') { throw 'WinForms-bron ziet het rapportresultaat niet.' }
if (!(Submit-CentreLocalTask $data 'OpslagArchief')) { throw 'WinForms kon geen lokale taak aanvragen.' }
Expect-FixtureStatus duplicate (Send-FixtureAction 'task.storage')
$scanLock=[IO.File]::Open((Join-Path $data 'opslagscan.lock'),'OpenOrCreate','ReadWrite','None')
try { & $ps51 -NoProfile -ExecutionPolicy RemoteSigned -File (Join-Path $root 'Onderhoud.ps1') }
finally { $scanLock.Dispose() }
$stored=Get-Content -Raw -LiteralPath $state | ConvertFrom-Json
if ($stored.OpslagArchief.Status -ne 'Uitgesteld' -or !(Test-Path -LiteralPath (Join-Path $data 'wachtrij\OpslagArchief.json'))) {
    throw 'Taakslot leidde niet tot uitstel met bewaarde aanvraag.'
}
$stored.OpslagArchief.Status='Bezig'
$stored.OpslagArchief.Volgende=''
Write-FixtureJson $state $stored
$before=@(Get-ChildItem -LiteralPath $data -Filter 'resultaat-*.txt' -File).Count
& $ps51 -NoProfile -ExecutionPolicy RemoteSigned -File (Join-Path $root 'Onderhoud.ps1')
& $ps51 -NoProfile -ExecutionPolicy RemoteSigned -File (Join-Path $root 'Onderhoud.ps1')
$stored=Get-Content -Raw -LiteralPath $state | ConvertFrom-Json
if ($stored.OpslagArchief.Status -ne 'Onbekend' -or @(Get-ChildItem -LiteralPath $data -Filter 'resultaat-*.txt' -File).Count -ne $before) {
    throw 'Onderbroken taak is blind herhaald.'
}
if ((Get-FileHash -LiteralPath (Join-Path $fixtureFiles 'Downloads\a.pdf')).Hash -cne $sha) { throw 'Fixturebron is gewijzigd.' }
"Fixture geslaagd: $fixture"
