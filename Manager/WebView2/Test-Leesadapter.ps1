$ErrorActionPreference = 'Stop'
$parent = New-Item -ItemType Directory -Force -Path (Join-Path $PSScriptRoot 'proef')
$fixture = New-Item -ItemType Directory -Path (Join-Path $parent.FullName ([guid]::NewGuid().ToString('N')))
$oldRoot = Split-Path $PSScriptRoot
$worker = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$testRoot = Join-Path $fixture.FullName 'Manager'
$data = Join-Path $testRoot 'Gegevens'
$adapter = Join-Path $testRoot 'WebView2\Read-ManagerData.ps1'
function Run([string]$action) {
    $result = ('{"action":"'+$action+'"}') | & $worker -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File $adapter
    if ($LASTEXITCODE) { throw "Leesadapter mislukt: $action" }
    ($result | ConvertFrom-Json).sections
}
function Verify($condition, [string]$message) {
    if (!$condition) { throw $message }
    "Geslaagd: $message"
}
try {
    $null = New-Item -ItemType Directory -Force -Path $data,(Join-Path $data 'wachtrij'),(Split-Path $adapter),(Join-Path $testRoot 'Modules')
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'Read-ManagerData.ps1') -Destination $adapter
    foreach ($module in 'VeiligeActies','Beleid','Automatisering','Centrum','Regels','Scannen','OneDriveProfiel','Diagnostiek') {
        Copy-Item -LiteralPath (Join-Path $oldRoot "Modules\$module.ps1") -Destination (Join-Path $testRoot 'Modules')
    }

    $missing = @(Run 'settings.read')
    Verify ($missing[0].status -eq 'missing' -and $missing[1].status -eq 'missing') 'Ontbrekende instellingen zijn zichtbaar en backendstandaarden worden apart gelabeld.'
    [IO.File]::WriteAllText((Join-Path $data 'centrum.json'), '{"Watcher":')
    $corrupt = @(Run 'settings.read')
    Verify ($corrupt[1].status -eq 'error' -and $null -eq $corrupt[1].rows[0][1]) 'Ongeldige JSON levert foutstatus en onbekende waarden.'

    $profilePath = Join-Path $data 'profiel.json'
    $emptyProfile = "{`r`n`r`n}"
    [IO.File]::WriteAllText($profilePath, $emptyProfile)
    $profile = @(Run 'cloud.evidence')[0]
    Verify ($profile.status -eq 'missing' -and $profile.rows[0][0] -eq 'Offline' -and
        $profile.rows[0][1] -eq 'Niet toegepast' -and [IO.File]::ReadAllText($profilePath) -ceq $emptyProfile) 'Een hersteld leeg profiel geeft de standaardstatus terug en blijft intact.'
    [IO.File]::WriteAllText($profilePath, '{"Modus":"Ongeldig"}')
    $profile = @(Run 'cloud.evidence')[0]
    Verify ($profile.status -eq 'error' -and $null -eq $profile.rows[0][0]) 'Een ongeldige profielstand blijft zichtbaar als fout.'

    [IO.File]::WriteAllText((Join-Path $data 'watcher-status.json'), (@{Tijd=[DateTimeOffset]::UtcNow.AddHours(-2).ToString('o');Bronnen=1} | ConvertTo-Json -Compress))
    [IO.File]::WriteAllText((Join-Path $data 'wachtrij\Rapport.json'), '')
    $stale = @(Run 'automation.status')
    Verify ($stale[0].status -eq 'stale' -and $stale[0].rows[0][1] -eq 1 -and $stale[1].rows[3][1] -eq 'In wachtrij') 'Verlopen heartbeat en lege wachtrijmarker worden afzonderlijk getoond.'

    [IO.File]::WriteAllText((Join-Path $data 'centrum-historie.jsonl'), ('{"Tijd":"2026-01-01T10:00:00.0000000+00:00","Taak":"Rapport","Status":"Gereed","Melding":"C:\\Privé\\gegevens <em>markering</em>"}' + [Environment]::NewLine + '{'), [Text.UTF8Encoding]::new($false))
    $history = @(Run 'reports.read')
    Verify ($history[0].status -eq 'partial' -and $history[0].rows.Count -eq 1 -and $null -eq $history[0].rows[0][3]) 'Beschadigde journalen behouden geldige rijen en schermen vrije tekst af.'

    $unknown = '{"action":"automation.enqueue"}' | & $worker -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File $adapter
    Verify ($LASTEXITCODE -eq 2 -and !$unknown) 'Adapter weigert muterende actie.'
} finally {
    $resolved = (Resolve-Path -LiteralPath $fixture.FullName).Path
    if ([IO.Path]::GetDirectoryName($resolved) -eq $parent.FullName -and !($fixture.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}
