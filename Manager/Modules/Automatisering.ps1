function Read-MaintenanceConfig([string]$Path) {
  $cfg=Get-Content -Raw -LiteralPath $Path -ErrorAction Stop | ConvertFrom-Json
  if ([int]$cfg.RapportIntervalDagen -lt 1 -or [int]$cfg.RapportIntervalDagen -gt 365 -or [int]$cfg.DuplicaatIntervalDagen -lt 1 -or [int]$cfg.DuplicaatIntervalDagen -gt 365) { throw 'Onderhoudsinterval moet tussen 1 en 365 dagen liggen.' }
  if ([int]$cfg.OrganiseerIntervalDagen -lt 1 -or [int]$cfg.OrganiseerIntervalDagen -gt 365) { throw 'Organisatie-interval moet tussen 1 en 365 dagen liggen.' }
  foreach($p in $cfg.ExtraUitsluitingen) { if (![IO.Path]::IsPathRooted($p)) { throw 'Uitsluitingen moeten absolute paden zijn.' } }
  return $cfg
}
function Test-MaintenanceDue($LastRun,[int]$Days,[datetime]$Now) {
  if (!$LastRun) { return $true }
  $dt=[datetime]::MinValue
  if (![datetime]::TryParse([string]$LastRun,[ref]$dt)) { throw 'Ongeldige laatste onderhoudsdatum.' }
  return $dt.AddDays($Days) -le $Now
}
