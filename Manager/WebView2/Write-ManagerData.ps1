#requires -Version 5.1
$ErrorActionPreference='Stop'
[Console]::OutputEncoding=[Text.UTF8Encoding]::new($false)
[Console]::InputEncoding=[Text.UTF8Encoding]::new($false)
$root=Split-Path $PSScriptRoot
$data=Join-Path $root 'Gegevens'

function Send-Result([string]$Status,[string]$Message) {
    [Console]::WriteLine((@{status=$Status;message=$Message} | ConvertTo-Json -Compress))
}
function Assert-Keys($Value,[string[]]$Keys) {
    if ($Value -isnot [pscustomobject] -or @($Value.PSObject.Properties).Count -ne $Keys.Count) { throw 'Ongeldige aanvraag.' }
    foreach ($key in $Value.PSObject.Properties.Name) {
        if ($key -cnotin $Keys) { throw 'Onverwacht veld.' }
    }
}
function Assert-Integer($Value,[int]$Minimum,[int]$Maximum) {
    if ($Value -isnot [int] -or $Value -lt $Minimum -or $Value -gt $Maximum) { throw 'Ongeldige numerieke instelling.' }
}
function Assert-String($Value,[int]$Maximum) {
    if ($Value -isnot [string] -or !$Value.Trim() -or $Value.Length -gt $Maximum -or $Value -match '[\x00-\x1f\x7f]') { throw 'Ongeldige tekst.' }
}
function Save-SafeSetting($ArgsObject) {
    Assert-Keys $ArgsObject @('key','before','value')
    $key=$ArgsObject.key
    Assert-String $key 32
    switch -CaseSensitive ($key) {
        'RapportIntervalDagen' { $file='instellingen.json'; $limits=@(1,365) }
        'DuplicaatIntervalDagen' { $file='instellingen.json'; $limits=@(1,365) }
        'AutomatischeDuplicaatScan' { $file='instellingen.json' }
        'AutomatischMedia' {
            if ($ArgsObject.value -isnot [bool] -or $ArgsObject.value) { throw 'Instelling valt buiten stap 8B.3.' }
            $file='instellingen.json'
        }
        'Rapport' { $file='centrum.json' }
        'Meldingen' { $file='centrum.json' }
        'MinimumVrijMiB' { $file='centrum.json'; $limits=@(100,1048576) }
        default { throw 'Instelling valt buiten stap 8B.3.' }
    }
    if ($limits) {
        Assert-Integer $ArgsObject.before $limits[0] $limits[1]
        Assert-Integer $ArgsObject.value $limits[0] $limits[1]
    } elseif ($ArgsObject.before -isnot [bool] -or $ArgsObject.value -isnot [bool]) { throw 'Ongeldige schakelaar.' }
    $lock=Open-CentreConfigLock $data
    try {
        $path=Assert-PlainPath (Join-Path $data $file)
        $config=if ($file -eq 'centrum.json') {
            $stored=Read-CentreJson $path
            if ($stored) { $stored } else { [pscustomobject]@{} }
        } else { Read-MaintenanceConfig $path }
        $current=if ($file -eq 'centrum.json') { (Get-CentreSettings $data)[$key] } else { $config.$key }
        if ($null -eq $current -or $current.GetType() -ne $ArgsObject.before.GetType()) { throw 'Instelling is onleesbaar.' }
        if ($current -eq $ArgsObject.value) { return }
        if ($current -ne $ArgsObject.before) { throw 'De instelling is ondertussen gewijzigd. Vernieuw de gegevens.' }
        if ($config.PSObject.Properties[$key]) { $config.$key=$ArgsObject.value }
        else { $config | Add-Member -NotePropertyName $key -NotePropertyValue $ArgsObject.value }
        Write-CentreJson $path $config -KeepPrevious
    } finally { $lock.Dispose() }
}
function Add-SafeRequest([string]$Task,[string]$Id,[long]$CloudFreeMiB=0) {
    $lock=Open-CentreLock (Join-Path $data 'aanvragen.lock')
    try {
        Assert-CentreOutputSpace $data 64MB
        $paused=Test-CentrePaused $data
        $folder=Assert-PlainPath (Join-Path $data 'aanvraagbewijzen')
        [void][IO.Directory]::CreateDirectory($folder)
        $receipt=Join-Path $folder ($Id+'.json')
        $existing=Read-CentreJson $receipt
        if ($existing) {
            if ($existing.Taak -cne $Task) { throw 'Dit aanvraagnummer is al gebruikt.' }
            if ($existing.Status -eq 'Gereserveerd') { Send-Result 'unknown' 'Uitkomst onbekend. Controleer de wachtrij en taakhistorie.' }
            else { Send-Result 'duplicate' 'Deze aanvraag is al verwerkt. Controleer de taakstatus.' }
            return
        }
        Write-CentreJson $receipt @{Taak=$Task;Status='Gereserveerd'}
        $added=if ($Task -in @('OneDrive','Integriteit')) {
            Submit-CentreCloudTask $data $Task $CloudFreeMiB
        } else { Add-CentreLocalTaskMarker $data $Task }
        Write-CentreJson $receipt @{Taak=$Task;Status=$(if ($added) {'In wachtrij'} else {'Dubbel'} )}
        if (!$added) { Send-Result 'duplicate' 'Deze taak staat al in de wachtrij of wordt uitgevoerd.' }
        elseif ($paused) { Send-Result 'queued' 'Aanvraag bewaard. De planner is gepauzeerd.' }
        else { Send-Result 'queued' 'Aanvraag bewaard. Bekijk de uitvoering in Automation Centre.' }
    } finally { $lock.Dispose() }
}

try {
    . (Join-Path $root 'Modules\VeiligeActies.ps1')
    foreach ($module in 'Beleid','Automatisering','Centrum','Regels','Scannen') {
        . (Assert-PlainPath (Join-Path $root "Modules\$module.ps1"))
    }
    Assert-ManagerPolicy
    $identity=[Security.Principal.WindowsIdentity]::GetCurrent()
    try {
        if (!$identity.User -or ([Security.Principal.WindowsPrincipal]::new($identity)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
            throw 'Open de Manager onder gewone gebruikersrechten.'
        }
    } finally { $identity.Dispose() }
    $line=[Console]::ReadLine()
    if (!$line -or [Text.Encoding]::UTF8.GetByteCount($line) -gt 16384) { throw 'Ongeldige aanvraag.' }
    $request=ConvertFrom-Json -InputObject $line
    Assert-Keys $request @('id','action','args')
    if ($request.id -isnot [string] -or $request.id -cnotmatch '^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$' -or
        $request.action -isnot [string]) { throw 'Ongeldige aanvraag.' }
    $arguments=$request.args
    Assert-CentreOutputSpace $data 2MB
    switch -CaseSensitive ($request.action) {
        {$_ -cin @('automation.pause','automation.stop','automation.resume')} {
            Assert-Keys $arguments @()
            $paused=$_ -cne 'automation.resume'
            Set-CentrePause $data $paused -SafeResume
            if ($paused) { Send-Result 'saved' 'Pauze actief. Lopend werk stopt op een veilige grens.' }
            else { Send-Result 'saved' 'Pauze opgeheven. De planner kan doorgaan.' }
        }
        {$_ -cin @('task.report','task.duplicates','task.storage','task.hashes')} {
            Assert-Keys $arguments @()
            $tasks=@{'task.report'='Rapport';'task.duplicates'='Duplicaten';'task.storage'='OpslagArchief';'task.hashes'='Hashes'}
            Add-SafeRequest $tasks[$_] $request.id
        }
        'settings.save' {
            Save-SafeSetting $arguments
            Send-Result 'saved' 'Instelling opgeslagen in de gedeelde Manager-configuratie.'
        }
        'rule.draft' {
            Assert-Keys $arguments @('title','source','target','pattern','priority')
            Assert-String $arguments.title 120
            Assert-String $arguments.target 240
            Assert-String $arguments.pattern 128
            Assert-Integer $arguments.priority 1 1000
            Assert-Integer $arguments.source 0 1
            if ($arguments.target -notmatch '^[A-Za-z]:\\[^:*?"<>|]+$' -or $arguments.pattern -match '[\\/:]') {
                throw 'Kies een bestaande toegestane doelmap en een bestandsnaampatroon.'
            }
            $scope=Get-CentreRuleScope
            $target=[IO.Path]::GetFullPath($arguments.target).TrimEnd('\')
            $exclusions=(Read-MaintenanceConfig (Assert-PlainPath (Join-Path $data 'instellingen.json'))).ExtraUitsluitingen
            if (Test-ManagerExtraExclusion $target $exclusions) { throw 'Deze doelmap is uitgesloten.' }
            $rule=@{Id=$request.id.Replace('-','');Titel=$arguments.title.Trim();Bron=$scope.Sources[$arguments.source]
                Doel=$target;Naam=$arguments.pattern.Trim();Prioriteit=$arguments.priority;MinKiB=0;MaxKiB=0}
            Save-CentreRuleDraft $data $rule $scope -NewOnly
            Send-Result 'saved' 'Regelconcept opgeslagen. Het staat uit en is onbeoordeeld.'
        }
        'rule.toggle' {
            Assert-Keys $arguments @('ruleid','revision','summary','enabled')
            Assert-String $arguments.ruleid 32
            Assert-String $arguments.revision 64
            Assert-String $arguments.summary 300
            if ($arguments.ruleid -cnotmatch '^[a-f0-9]{32}$' -or
                $arguments.revision -cnotmatch '^[a-f0-9]{64}$' -or $arguments.enabled -isnot [bool]) { throw 'Ongeldige aanvraag.' }
            Set-CentreRuleEnabled $data $arguments.ruleid $arguments.revision $arguments.enabled (Get-CentreRuleScope) $arguments.summary
            if ($arguments.enabled) {
                $null=Add-CentreRequest $data 'Regels' -Coalesce
                if (Test-CentrePaused $data) { Send-Result 'saved' 'Regel goedgekeurd. De planner blijft gepauzeerd.' }
                else { Send-Result 'saved' 'Regel goedgekeurd. De planner beoordeelt de regel bij de volgende uitvoering.' }
            } else { Send-Result 'saved' 'Regel uitgeschakeld.' }
        }
        'batch.restore' {
            Assert-Keys $arguments @('batchid','revision')
            Assert-String $arguments.batchid 32
            Assert-String $arguments.revision 64
            if ($arguments.batchid -cnotmatch '^[a-f0-9]{32}$' -or
                $arguments.revision -cnotmatch '^[a-f0-9]{64}$') { throw 'Ongeldige aanvraag.' }
            $journal=Join-Path $data ('acties-'+$arguments.batchid+'.jsonl')
            $script=Assert-PlainPath (Join-Path $root 'HerstelWerk.ps1')
            $result=@(& $script -Journal $journal -ExpectedHash $arguments.revision)
            if ($result.Count -ne 1 -or $result[0] -cnotmatch '^\d+ bestanden hersteld; back-up behouden\.$') {
                throw 'Hersteluitkomst onbevestigd.'
            }
            Send-Result 'saved' $result[0]
        }
        'file.move' {
            Assert-Keys $arguments @('source','name','target','revision')
            Assert-Integer $arguments.source 0 1
            Assert-String $arguments.name 160
            Assert-String $arguments.target 240
            Assert-String $arguments.revision 64
            if ($arguments.name -match '[\\/:*?"<>|]|[. ]$' -or
                $arguments.target -notmatch '^[A-Za-z]:\\[^:*?"<>|]+$' -or
                $arguments.target -match '\\\.{1,2}(?:\\|$)' -or
                $arguments.revision -cnotmatch '^[a-f0-9]{64}$') { throw 'Ongeldige aanvraag.' }
            Initialize-ManagerPrivacy $root
            $scope=Get-CentreRuleScope
            $source=Join-Path $scope.Sources[$arguments.source] $arguments.name
            $null=Invoke-CentreSingleMove $data $scope $source $arguments.target -ExpectedRevision $arguments.revision
            Send-Result 'saved' 'Bestand ingedeeld. De back-up en het hersteljournaal zijn opgeslagen.'
        }
        'media.organize' {
            Assert-Keys $arguments @('count','revision')
            Assert-Integer $arguments.count 1 100
            Assert-String $arguments.revision 64
            if ($arguments.revision -cnotmatch '^[a-f0-9]{64}$') { throw 'Ongeldige aanvraag.' }
            $script=Assert-PlainPath (Join-Path $root 'OrganiseerWerk.ps1')
            $result=@(& $script -ExpectedRevision $arguments.revision -ExpectedCount $arguments.count)
            if ($result.Count -ne 1 -or $result[0] -cnotmatch '^\d+ bestanden verplaatst\. Journaal: .+$') {
                throw 'Indelingsuitkomst onbevestigd.'
            }
            Send-Result 'saved' 'Media ingedeeld. Bekijk het resultaat bij Herstelhistorie en batches.'
        }
        'cloud.backup' {
            Assert-Keys $arguments @('free')
            Assert-Integer $arguments.free 1 100000000
            Assert-CentreOnline $data
            . (Assert-PlainPath (Join-Path $root 'Modules\BackupPlan.ps1'))
            Add-SafeRequest OneDrive $request.id $arguments.free
        }
        'cloud.integrity' {
            Assert-Keys $arguments @()
            Assert-CentreOnline $data
            . (Assert-PlainPath (Join-Path $root 'Modules\BackupPlan.ps1'))
            Add-SafeRequest Integriteit $request.id
        }
        'version.restore' {
            Assert-Keys $arguments @('reference','target')
            Assert-String $arguments.reference 134
            Assert-String $arguments.target 240
            if ($arguments.reference -cnotmatch '^[a-f0-9]{64}-[a-f0-9]{64}\.json$' -or
                $arguments.target -notmatch '^[A-Za-z]:\\[^:*?"<>|]+$' -or
                $arguments.target -match '\\\.{1,2}(?:\\|$)|[. ]$') { throw 'Ongeldige aanvraag.' }
            Assert-CentreOnline $data
            Initialize-ManagerPrivacy $root
            . (Assert-PlainPath (Join-Path $root 'Modules\VersieBackup.ps1'))
            . (Assert-PlainPath (Join-Path $root 'Modules\BackupPlan.ps1'))
            Invoke-CentreVersionRestore $data $arguments.reference $arguments.target
            Send-Result 'saved' 'Versie hersteld naar het bevestigde nieuwe bestand.'
        }
        default { throw 'Deze actie valt buiten stap 8B.3.' }
    }
} catch {
    $failure=$_.Exception.GetBaseException()
    if ($failure -is [IO.IOException] -and ($failure.HResult -band 0xffff) -in @(32,33)) {
        Send-Result 'busy' 'Een andere Manager-bewerking gebruikt deze gegevens. Controleer de status.'
    } else {
        # Return only messages emitted by the closed adapter and the intentional backend gates.
        $safe=@('Ongeldige aanvraag.','Onverwacht veld.','Ongeldige numerieke instelling.','Ongeldige tekst.',
            'Instelling valt buiten stap 8B.3.','Ongeldige schakelaar.','Instelling is onleesbaar.',
            'De instelling is ondertussen gewijzigd. Vernieuw de gegevens.','Dit aanvraagnummer is al gebruikt.',
            'De regel is intussen gewijzigd. Open regelbeheer opnieuw.','De getoonde regel wijkt af. Vernieuw de gegevens.',
            'De getoonde batch is gewijzigd. Vernieuw de gegevens.',
            'Het bronbestand is gewijzigd. Vernieuw de gegevens.','Automatisering is gepauzeerd.',
            'Het bronbestand of doel is geblokkeerd.','Het bestand is nog niet stabiel of is in gebruik.',
            'Het mediavoorstel is gewijzigd. Vernieuw de gegevens.',
            'Cloudtaken wachten op het onlineprofiel.','Persoonlijke back-up is nog niet geactiveerd.',
            'Back-upconfiguratie valt buiten het goedgekeurde bereik.','Er is nog geen back-upjournaal.',
            'Het hersteldoel is uitgesloten of heeft een ongeoorloofd bestandstype.',
            'Hersteldoel valt buiten de goedgekeurde persoonlijke mappen.','Hersteldoel bestaat al.',
            'Geen overeenstemmend herstelbewijs gevonden.','De herstelversie valt onder de privacyuitsluitingen.',
            'Hersteld bestand of open herstelregistratie. Controleer het journaal.',
            'Kies een bestaande toegestane doelmap en een bestandsnaampatroon.','Deze doelmap is uitgesloten.',
            'Kies een bestaande toegestane submap onder C:\Data.','Deze actie valt buiten stap 8B.3.',
            'De instelling voor automatische media-indeling is onleesbaar.',
            'Hervatten in het onlineprofiel wacht op vrijgave en een bevestigde profielstand.',
            'Onvoldoende vrije ruimte voor de taak en de lokale reserve.','Open de Manager onder gewone gebruikersrechten.')
        if ($failure.Message -cin $safe) { Send-Result 'rejected' $failure.Message }
        else { Send-Result 'unknown' 'De bewerking kon niet worden bevestigd. Vernieuw de gegevens en controleer de status.' }
    }
}
