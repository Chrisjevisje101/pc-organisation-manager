$ErrorActionPreference='Stop'; $root=$PSScriptRoot
. (Join-Path $root 'Modules\VeiligeActies.ps1'); . (Join-Path $root 'Modules\VersieBackup.ps1'); . (Join-Path $root 'Modules\BackupPlan.ps1')
$one=[Environment]::GetEnvironmentVariable('OneDrive','User'); if (!$one) { $one=$env:OneDrive }
if (!$one) { throw 'Lokale OneDrive-map ontbreekt.' }
$script:ManagerAllowedCloudRoot=$one
$null=Assert-PlainPath $one
if (!(Test-Path -LiteralPath $one -PathType Container)) { throw 'Lokale OneDrive-map ontbreekt.' }
$id=[guid]::NewGuid().ToString('N'); $dest=Join-Path $one ('PC Organisation Manager Test\'+$id)
$local=Join-Path $root ('Tests\onedrive-'+$id); [IO.Directory]::CreateDirectory($local) | Out-Null
$null=Assert-PlainPath $dest
[IO.Directory]::CreateDirectory($dest) | Out-Null; $null=Assert-PlainPath $dest
$source=Join-Path $local 'voorbeeld.txt'; $journal=Join-Path $local 'journaal.jsonl'
[IO.File]::WriteAllText($source,'Synthetische testversie 1')
$null=Save-BackupVersion $source $dest $journal 1MB
[IO.File]::WriteAllText($source,'Synthetische testversie 2')
$null=Save-BackupVersion $source $dest $journal 1MB
$versions=@(Get-Content $journal | ConvertFrom-Json | Where-Object Event -eq BackupComplete)
if ($versions.Count -ne 2) { throw 'Niet twee versies geregistreerd.' }
$references=@(Get-BackupReferences $dest)
if ($references.Count -ne 2) { throw 'Herstelindex bevat niet twee versies.' }
$old=@($references | Where-Object Hash -eq $versions[0].Hash)
if ($old.Count -ne 1) { throw 'Oorspronkelijke versie ontbreekt in herstelindex.' }
$restore=Join-Path $local 'hersteld.txt'; Restore-BackupVersion $old[0] $restore $journal
if ([IO.File]::ReadAllText($restore) -ne 'Synthetische testversie 1') { throw 'Teruggezette testversie wijkt af.' }
[pscustomobject]@{Resultaat='Twee lokale OneDrive-testversies en herstel geverifieerd'; Doel=$dest; CloudSynchronisatie='Niet bevestigd'; Journaal=$journal}
