# Duplicatendetectie voor de drie eerder gecontroleerde series, alleen reguliere videobestanden.
function Find-SeriesDuplicates {
  $base = 'C:\Data\07 - Media\Series'
  $skip = '(?i)password|wachtwoord|credential|token|secret|private.?key|authenticat|paspoort|passport|pinpas|betaalpas|bankkaart|handtekening|signature|pasfoto|barcode|(^|[_. -])qr(code)?($|[_. -])'
  $exclusion = Join-Path (Split-Path $PSScriptRoot -Parent) 'Migratie\Uitgesloten-authenticatie-hashes-v2.json'
  if ((Get-FileHash -LiteralPath $exclusion -Algorithm SHA256).Hash -cne 'BE6C144F6DED5A969ADF373E1144578969D4836558F14504950D9C8C6207D1B5') { throw 'De bestaande uitsluitingsregistratie ontbreekt of is gewijzigd.' }
  $excluded = [Collections.Generic.HashSet[string]]::new([string[]]((Get-Content -Raw -LiteralPath $exclusion | ConvertFrom-Json).Hashes),[StringComparer]::OrdinalIgnoreCase)
  $files = foreach ($series in 'The Pacific','Band of Brothers','The White Lotus') {
    $path = Join-Path $base $series
    if (!(Test-Path -LiteralPath $path -PathType Container)) { continue }
    $ancestor = Get-Item -LiteralPath $path -Force
    while ($ancestor) { if ($ancestor.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Een map is een koppeling; scan gestopt.' }; $ancestor = $ancestor.Parent }
    Get-ChildItem -LiteralPath $path -File -Force | Where-Object { !($_.Attributes -band ([IO.FileAttributes]::ReparsePoint -bor [IO.FileAttributes]::Hidden -bor [IO.FileAttributes]::System -bor [IO.FileAttributes]::Offline)) -and $_.Extension -match '(?i)^\.(mkv|mp4|avi|mov)$' -and $_.FullName -notmatch $skip }
  }
  $matches = @($files | Group-Object Length | Where-Object Count -gt 1 | ForEach-Object { $_.Group } | ForEach-Object {
    $before = Get-Item -LiteralPath $_.FullName -Force
    $hash = (Get-FileHash -LiteralPath $before.FullName -Algorithm SHA256).Hash
    $after = Get-Item -LiteralPath $before.FullName -Force
    if ($before.Length -ne $after.Length -or $before.LastWriteTimeUtc -ne $after.LastWriteTimeUtc) { throw 'Bestand is tijdens de scan gewijzigd; scan gestopt.' }
    if (!$excluded.Contains($hash)) { [pscustomobject]@{ Hash=$hash; Pad=$before.FullName } }
  } | Group-Object Hash | Where-Object Count -gt 1)
  if (!$matches.Count) { return 'Geen duplicaten gevonden binnen de gecontroleerde series. Alleen bestanden met gelijke grootte zijn gehasht.' }
  return (($matches | ForEach-Object { @('SHA-256: ' + $_.Name) + @($_.Group | ForEach-Object { '  ' + $_.Pad }) }) -join "`r`n")
}
