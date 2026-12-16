$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '..\Modules\VeiligeActies.ps1')
. (Join-Path $PSScriptRoot '..\Modules\Scannen.ps1')
Initialize-ManagerPrivacy (Split-Path $PSScriptRoot -Parent)
. (Join-Path $PSScriptRoot '..\Modules\Organiseren.ps1')
$t=Join-Path $PSScriptRoot ('organiseer-' + [guid]::NewGuid().ToString('N')); foreach($d in @($t,(Join-Path $t 'in'),(Join-Path $t 'uit'),(Join-Path $t 'backup'))) { [IO.Directory]::CreateDirectory($d)|Out-Null }
[IO.File]::WriteAllText((Join-Path $t 'in\beeld.jpg'),'test media'); [IO.File]::WriteAllText((Join-Path $t 'in\document.pdf'),'test document'); [IO.File]::WriteAllText((Join-Path $t 'in\password.jpg'),'test password')
(Get-Item (Join-Path $t 'in\beeld.jpg')).LastWriteTimeUtc=[datetime]::UtcNow.AddHours(-2)
$plan=@(Get-OrganizePlan (Join-Path $t 'in') (Join-Path $t 'uit'))
if ($plan.Count -ne 2 -or @($plan | Where-Object Category -eq Media).Count -ne 1 -or @($plan | Where-Object Category -eq Beoordelen).Count -ne 1) { throw 'Plan onjuist.' }
$journal=Join-Path $t 'journaal.jsonl'; Invoke-OrganizePlan $plan (Join-Path $t 'backup') $journal
$entry=Get-Content $journal | ConvertFrom-Json | Where-Object Event -eq MoveComplete; Undo-VerifiedMove $entry $journal
if (!(Test-Path (Join-Path $t 'in\beeld.jpg')) -or !(Test-Path (Join-Path $t 'in\document.pdf')) -or !(Test-Path (Join-Path $t 'in\password.jpg'))) { throw 'Rollback of uitsluiting faalt.' }
[IO.Directory]::CreateDirectory((Join-Path $t 'uit\beeld.jpg')) | Out-Null
$conflict=@(Get-OrganizePlan (Join-Path $t 'in') (Join-Path $t 'uit') | Where-Object Category -eq Media)
if ($conflict.Count -ne 1 -or !$conflict[0].Conflict) { throw 'Bezet doel niet herkend.' }
'Classificatie, privacyfilter, organisatie en rollback geslaagd.'
