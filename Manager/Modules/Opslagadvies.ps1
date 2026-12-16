function Get-CleanupSuggestions($Files,[datetime]$Now) {
  $files=@($Files)
  $large=@($files | Where-Object { $_.Length -ge 1GB })
  $old=@($files | Where-Object { $_.LastWriteTime -lt $Now.AddYears(-2) })
  if ($large.Count) {
    $bytes=($large | Measure-Object Length -Sum).Sum
    'Beoordeel {0} bestanden van minimaal 1 GiB (samen {1:N1} GiB) in de lijst met grote bestanden. Controleer of ze nog nodig zijn en waar een betrouwbare kopie staat.' -f $large.Count,($bytes/1GB)
  } else { 'In het onderzochte bereik zijn geen bestanden van minimaal 1 GiB gevonden.' }
  if ($old.Count) { 'Beoordeel {0} bestanden ouder dan twee jaar als mogelijke archiefkandidaten; leeftijd bewijst niet dat een bestand gemist kan worden.' -f $old.Count }
  else { 'In het onderzochte bereik zijn geen bestanden ouder dan twee jaar gevonden.' }
  'Vergelijk duplicaatgroepen via Bestandsanalyse en beoordeel welke exemplaren nodig zijn. De manager verplaatst of verwijdert hierbij niets.'
}
