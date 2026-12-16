$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '..\Modules\VeiligeActies.ps1')
. (Join-Path $PSScriptRoot '..\Modules\Scannen.ps1')
. (Join-Path $PSScriptRoot '..\Modules\VersieBackup.ps1')
. (Join-Path $PSScriptRoot '..\Modules\BackupPlan.ps1')
Initialize-ManagerPrivacy (Split-Path $PSScriptRoot -Parent)
$script:ManagerExclude='(?i)(^|\\)(Windows|AppData)(\\|$)'
$t=Join-Path $PSScriptRoot ('backup-plan-' + [guid]::NewGuid().ToString('N')); $src=Join-Path $t 'src'; $dst=Join-Path $t 'dst'; foreach($d in @($t,$src,$dst)) { [IO.Directory]::CreateDirectory($d)|Out-Null }
[IO.File]::WriteAllText((Join-Path $src 'doc.txt'),'synthetisch'); [IO.File]::WriteAllText((Join-Path $src 'password.txt'),'synthetisch')
$c=[pscustomobject]@{Bronnen=@($src);Extensies=@('.txt');MaximumBytes=5000;PersoonlijkeKopieActief=$true}; $p=New-BackupPlan $c
if ($p.Count -ne 1) { throw 'Plan of privacyuitsluiting faalt.' }
$j=Join-Path $t 'backup.jsonl'; Invoke-BackupPlan $p $c $dst $j 5000 (Get-Date)
if (@(Get-Content $j | ConvertFrom-Json | Where-Object Event -eq BackupComplete).Count -ne 1) { throw 'Back-upplan niet uitgevoerd.' }
try { Invoke-BackupPlan $p $c $dst $j 0 (Get-Date); throw 'Quotacontrole faalde.' } catch { if ($_.Exception.Message -eq 'Quotacontrole faalde.') { throw } }
$references=@(Get-BackupReferences $dst)
if ($references.Count -ne 1 -or $references[0].Source -ne (Join-Path $src 'doc.txt')) { throw 'Zelfstandige herstelindex ontbreekt.' }
$record=$references[0]
$restore=Join-Path $src 'hersteld.txt'; Restore-ApprovedBackupVersion $record $restore $dst $c $j
if ([IO.File]::ReadAllText($restore) -ne 'synthetisch') { throw 'Versieherstel mislukt.' }
try { Restore-ApprovedBackupVersion $record (Join-Path $t 'buiten.txt') $dst $c $j; throw 'Bereikcontrole faalde.' } catch { if ($_.Exception.Message -eq 'Bereikcontrole faalde.') { throw } }
$recorded=Get-Content $j | ConvertFrom-Json | Where-Object Event -eq BackupComplete
$file=$p.Files[0]
$index=@{}
$index[$file.Source]=@{
  Size=$file.Size; Ticks=$file.Ticks; Creation=$file.Creation
  Versie=[IO.Path]::GetFileName($recorded.Version);Verwijzing=[IO.Path]::GetFileName($recorded.Reference)
}
if (@(Get-BackupPendingFiles $p $index $dst).Count) { throw 'Ongewijzigde versie is opnieuw gepland.' }
$index[$file.Source].Ticks--
if (@(Get-BackupPendingFiles $p $index $dst).Count -ne 1) { throw 'Gewijzigde versie ontbreekt in het incrementele plan.' }
$index[$file.Source].Ticks++
$index[$file.Source].Verwijzing=$index[$file.Source].Verwijzing -replace '^.','z'
if (@(Get-BackupPendingFiles $p $index $dst).Count -ne 1) { throw 'Ontbrekende herstelverwijzing is niet gepland.' }
$result=Invoke-BackupPlan $p $c $dst $j 5000 (Get-Date) { $true }
if ($result -ne $false -or @(Get-Content $j | ConvertFrom-Json | Where-Object Event -eq BackupComplete).Count -ne 1) { throw 'Gepauzeerd back-upplan heeft verwerkt.' }
'Back-upplan, incrementele selectie, privacyfilter, pauze, quota, herstel en bereikcontrole geslaagd.'
