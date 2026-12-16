$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot -Parent
. (Join-Path $root 'Modules\VeiligeActies.ps1'); . (Join-Path $root 'Modules\Scannen.ps1'); . (Join-Path $root 'Modules\Automatisering.ps1')
Initialize-ManagerPrivacy $root
$cfg=Read-MaintenanceConfig (Join-Path $root 'Gegevens\instellingen.json')
$roots=@([IO.DriveInfo]::GetDrives() | Where-Object { $_.DriveType -eq [IO.DriveType]::Fixed -and $_.IsReady } | ForEach-Object Name)
$files=@(Get-SafeCandidates $roots @($cfg.ExtraUitsluitingen))
$eligible=@($files | Group-Object Length | Where-Object Count -gt 1 | ForEach-Object { $_.Group })
$cached=Get-Content -Raw -LiteralPath (Join-Path $root 'Gegevens\duplicaten-cache.json') | ConvertFrom-Json
$lookup=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
foreach($row in $cached) { if($row.Path) { $null=$lookup.Add($row.Path) } }
$missing=@($eligible | Where-Object { !$lookup.Contains($_.FullName) })
$summary=@($missing | Group-Object Extension | Sort-Object Count -Descending | Select-Object Name,Count)
$cacheTime=(Get-Item (Join-Path $root 'Gegevens\duplicaten-cache.json')).LastWriteTimeUtc
$age=@($missing | Group-Object { if ($_.LastWriteTimeUtc -gt $cacheTime) {'Na cache gewijzigd'} else {'Niet na cache gewijzigd'} } | Select-Object Name,Count)
$locations=@($missing | Group-Object { if ($_.FullName -match '(?i)^C:\\Data\\') {'C:\Data'} elseif ($_.FullName -match '(?i)^C:\\Users\\') {'C:\Users'} else {'Overige lokale mappen'} } | Select-Object Name,Count)
[pscustomobject]@{Kandidaten=$eligible.Count;NietInCache=$missing.Count;Extensies=$summary; Wijziging=$age; Locaties=$locations} | ConvertTo-Json -Depth 4
